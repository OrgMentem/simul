# Phone

## Open Simul on the iPhone

Choose **Show Simul** in Tern's palette. The command needs Simul in Tern's
Plugins folder on the iPhone. See [Install](../install.md).

Keep a Tern window open on the Mac. It supplies the agent data and handles
your actions. Until the phone receives the agent list, it says `loading agents…`.

![Agents view in portrait with the bottom bar](../assets/screenshots/phone-needs.png)

## Use the bottom bar

With the controls on the right-thumb layout, read the table from top to bottom
for their order from left to right.

| Control | Tap | Touch and hold |
| --- | --- | --- |
| Projects toggle | Open Projects as you left it. In Projects, a tap on either half switches between cards by project (folder) and cards by layer (columns). The lit half shows its word. A dot means an agent in another window needs you. | See which windows need you, show the tour again, open Settings, or switch thumbs. |
| Find | Open the keyboard and type to find a card. Tap **‹** or press Return to keep the query and open the first match. Tap **×** to clear it. | Opens the pane menu. |
| **＋** | Choose a project for a new agent. | Focuses the field. |
| Lane toggle | Switch between Needs you and Working, or return from Idle to Needs you. From Projects, return to Agents. The lit lane shows its name and count. The rail shows the open card's position. The other lane shows its count. The working icon spins while agents work. | Review **Restart older omp**, open a recent agent, or go to the first Idle, warm, or cold card. |

The lane menu lists up to five recent agents, newest at the bottom. It skips
the open card and its two neighbors, which you can reach with a tap.

![Lane menu with recent agents and idle choices](../assets/screenshots/phone-hold-lanes.png)

Find shows a funnel and the text of the active query. Tap the history
icon beside **×** to include closed sessions without closing the keyboard.
In Projects, the first match opens inside its project.
See [Find and resume sessions](find-sessions.md).

The view menu lists windows with agents that need you. An open window's row shows its count but does not switch windows.
For a closed window, see [An agent is in a closed window](../reference/troubleshooting.md#an-agent-is-in-a-closed-window).
A narrow Mac window has the same bottom bar but no hold menus; use the [keys](../reference/keys.md).

In Projects, tap the layers button at the start of Find to open the layers
menu (**What you see**) over the bar, at most half the screen high. The
cards behind it keep their scroll. Touch and hold a layer, then drag it to
change the order. A layer's pen opens its sheet in the menu's place. See
[Layers](projects-view.md#layers). Tap Find to show the
[spheres](spheres-and-focus.md) above its field; typing folds them into the eye
in Find. With Find closed, a small slashed eye and a number on its outline
count the agents out of view that need you. On a narrow phone, each count
in the bar is a small badge on its button, and a zero shows none.

## Browse and open cards

**Browse with taps.** Tap a card to open it. Tap the header above it for the
previous card, or the header below it for the next. Keep tapping the same
spot to move through the lane. Scroll inside the message to read it without moving the lane.

![Open card between the previous and next headers](../assets/screenshots/phone-carousel.png)

**Close with a header tap.** Tap the open card's own header to close it.
On the first card, its header takes the place of the previous header.
To open the agent's pane on the Mac, double-tap its header or tap its message.

On a [code block](agents-view.md#use-a-code-block), tap **Copy** to copy the code or **Run** to see its output inside the card.

![Shell output under a command on the open card](../assets/screenshots/code-phone.png)

Tap the check mark on a Needs you card to dismiss it. The bar tells you where it went.
A working card has **×** and a stop control in its empty reply field.
On an open idle card, **×** closes the card. A parked agent offers **Bring back**.
For a red context percentage and the handoff action, see [The Agents view](agents-view.md).

**With the keyboard up.** Tap the reply field or a dialog's answer field.
The card grows taller and keeps the field in view. The bottom bar, lane
facts, and quick replies disappear. The next card shows only its header.
Tap the card to put the keyboard away before you close the card.

![Open card while typing a reply](../assets/screenshots/phone-keyboard.png)

## Reply or answer a dialog

Type in the reply field and tap the send button on its right. A quick reply
sends immediately; its keyboard shortcut still works while the buttons are hidden.

In a dialog, scroll from the agent's message to the question.
Tap an option to answer, or select the options and send your choices.
Tap the answer field or an option's pencil to type. If the card says
`answer in its pane`, double-tap the header to open the pane on the Mac.
See [Answer a dialog](dialogs.md).

![Dialog with answer options on the phone](../assets/screenshots/phone-dialog-options.png)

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

1. Tap **＋** in the bottom bar. The keyboard opens with **Find a project**.
2. Tap a project, or type and press Return for the first match. For a new project, enter its name and tap the arrow.
3. Type the prompt and tap send. The agent opens on the Mac.

    ![First message for a new project](../assets/screenshots/phone-new-agent-project.png)

To leave the form, tap its grab bar or **×**. A downward swipe does not close it.
See [New agent](new-agent.md).

## Projects on the phone

Tap the folder in the bottom bar. Project cards fill one column.
Tap a project's header to fold it. Tap an agent's line to open its card in
place; tap the agent's header to return to the line.

Tap the project's **＋** to type a prompt for a new agent in that project.
To reopen a closed session from its project card, see [Find and resume sessions](find-sessions.md).

![Agent open inside its project card](../assets/screenshots/phone-projects-open.png)

## Settings that matter on the phone

Open [Settings](settings.md) from the header or hold the projects toggle.

- **Settings → Display → Controls side** mirrors the controls and lane rail. The back arrow stays left of Find. With the rail on the left, tap just inside the screen edge; Tern uses the edge for its back gesture.
- **Settings → Display → Hide Tern top bar** hides the bar only on the Simul tab, upright and on its side. Upright, swipe from the left edge to open Tern's menu. On its side, Tern has no such swipe: turn the phone upright to switch tabs. This setting does not affect the Mac.

Tap outside a sheet to close it. Notices such as `busy, try again` appear at the bottom.

## On its side

Turn the iPhone sideways to give the current lane the full height.
Needs you and Idle use two columns. Working keeps one, and the lane header disappears.
An open card fills the lane. Scroll inside it: the header and shortcuts can
scroll out of view, but the reply field stays at the bottom.

Quick replies fit in one row. The bottom bar keeps its portrait controls,
with more room for Find. Turning the phone upright restores one column,
even with the keyboard open.

![Open idle card with the landscape bottom bar](../assets/screenshots/phone-side-idle.png)

