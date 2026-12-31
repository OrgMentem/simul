# Phone

Simul on the iPhone is a layout of the same Simul you use on the Mac. An
open Tern window on the Mac supplies the agent list and handles your actions.
The phone changes how you move between views and how the cards make room for
the keyboard. [The Agents view](agents-view.md), [Replying](replying.md) and
[Dialogs](dialogs.md) cover the actions both layouts share.

## Open Simul on the iPhone

After you [install Simul](../install.md), **Show Simul** in Tern's palette on
the iPhone shows placeholders until the Mac supplies the list.

While a card is open, Simul dims the other headers in its lane. Tap the
open card’s header to fold it and see the whole lane at normal brightness.

![The Agents view and the bottom bar](../assets/screenshots/phone-needs.png)

## Use the bottom bar

- The lane toggle on the left switches between **Needs** and **Working**. From **Idle**
  it returns to **Needs**, and from Arena it returns to Agents. The
  numbers count cards. **Working** can also count agents from crews in
  **Needs you**. See [Read the Working count](crews.md#read-the-working-count).
- **＋** opens the project picker for a [new agent](#new-agent).
- The Arena toggle on the right returns to the last page you used in [Arena](projects-view.md).
  In Arena, it switches between **Projects** and [**Kit**](kit.md).

When you [close an agent](agents-view.md#open-a-card) without a confirmation,
the active half of the toggle becomes **Undo** for six seconds. The ring around
it shows the time left, and a number shows how many closes wait. The other
half still switches the view. A close that you confirm has no **Undo**.

Hold the lane toggle for recent agents and **Idle**. When **Idle: warm** or
**Idle: cold** appears, it opens the first card of that kind. The menu offers
[**Restart older omp**](../reference/troubleshooting.md#an-agent-still-uses-an-older-omp)
when it has agents to review.

![The lane menu with recent agents and Idle choices](../assets/screenshots/phone-hold-lanes.png)

A dot on the Arena toggle means an agent in another window needs you, or a Simul update waits.
Hold the toggle to see which windows need you. An open window's entry shows
its count but does not switch windows. For a closed window, see
[Troubleshooting](../reference/troubleshooting.md#an-agent-is-in-a-closed-window).

The same menu offers **Show the tour** and **Settings**. A narrow Mac window
uses the same bar without the hold menus. Use [Simul keys](../reference/keys.md) there.

### Find a card

Find filters Agents or the current Arena page as you type. The back arrow or `⏎` closes
Find and puts the keyboard away, but keeps the query. If the first match is
an agent, its card opens in its lane or project. The funnel means a query
is still active; **×** clears it. The history icon shows matching closed
sessions without hiding the keyboard. See [Find and resume sessions](find-sessions.md).

Find's eye controls [Shown spheres](spheres-and-focus.md). When Find is
closed, the slashed eye counts agents out of view that need you.

### Open the layers menu

In **Arena › Projects**, the [layers menu](project-layers.md#layers) sits beside Find.
If a query hides the button, open Find or clear the query. The layer's pen
opens its sheet. See [Change the order of layers](project-layers.md#change-the-order-of-layers)
for the drag grip.

![A layer's sheet in Projects](../assets/screenshots/phone-layer-sheet.png)

## Browse and open cards

Tap a pip on the [rail](agents-view.md#read-the-rail) to open a card.
Tap just to the right of the coloured bar. Tern uses the outer edge for Back.
The card's scrollbar stays on the right.

An open card scrolls its message without moving the lane. The headers above
and below it open the previous and next cards. Its own header folds the
card. To go to the agent's pane, see [Open an agent's pane](#open-an-agents-pane).

- While the card's reply field has focus, a tap on its header only puts the
  keyboard away. A tap on the message puts it away too. A drag on the
  message scrolls it and keeps the keyboard. A touch and hold there keeps
  the field.
- Tap a nearby header to switch cards. A double tap does not open a pane.
  You can copy text as soon as the card opens.

![An open card with the headers of nearby cards](../assets/screenshots/phone-carousel.png)

Hold a **Needs you** card's header for **Dismiss**, which leaves the pane
open. On a working card, **Stop** can appear in the empty reply field. See
[The Agents view](agents-view.md#open-a-card) for closing a pane, stopping a
turn and bringing back a parked agent.
A [code block](agents-view.md#use-a-code-block) shows only **Copy** on the
phone. **Run** needs the Mac or Linux.

### Open an agent's pane

Hold the card's header and choose **Open pane**. On a crew card, hold the
member's tab. The pane shows on the phone, and the Mac's window goes to it
too. The phone needs no copy of Simul for it. A parked agent does not have
**Open pane**.

Your first message in that pane brings the phone back to Simul once the
agent has it, and the Mac's window comes back too. This works for 30 minutes
after **Open pane**. An answer to a dialog does not bring you back. To stay
in the pane, turn off **Return after a message** in
[Settings › Display › Phone](settings.md#phone).

To come back yourself, select Simul's tab in Tern's sidebar. See
[Known limits](../reference/limits.md#session-folders-and-project-cards) for the cases where
Simul does not bring you back.

## Reply or answer a dialog

While you type a [reply](replying.md), the card keeps the field in view and
hides the bottom bar and quick replies. A quick reply needs no send button, but Simul can
ask first for code or a cold cache. Its
[shortcut](../reference/keys.md) still works while its button is out of view.

![A reply field with the keyboard open](../assets/screenshots/phone-keyboard.png)

An omp [dialog](dialogs.md#choose-an-answer) puts the question below the
agent's message. A command that waits for typed input shows its last lines
([Answer a command that waits for input](dialogs.md#answer-a-command-that-waits-for-input)).
If the card says **Answer in its pane**, tap it to go to the agent's pane.

![A dialog with answer options](../assets/screenshots/phone-dialog-options.png)

### Paste an image

Universal Clipboard carries the image from the iPhone to the Mac. Simul
reads the Mac's clipboard, not the phone's. Copy the image on the phone,
then use **Paste** from Tern's hold menu in the reply field or the new
agent's message field. A successful paste adds a numbered token.

`The Mac's clipboard holds no image` means Simul could not get a supported
image from the Mac's clipboard. Copy the image again with the Mac awake and
near the phone, then paste within two minutes. See
[Images and long pastes](replying.md#images-and-long-pastes) and
[Known limits](../reference/limits.md#display-and-alerts).

### Attach an image from the inbox

When an image waits in Simul's inbox folder, a chip with its thumbnail shows
in the field. Tap the chip to attach the images. Simul takes them out of the
inbox, the same as pasted images. The keyboard stays open, so
you can continue to type. See
[Images from the inbox](replying.md#images-from-the-inbox) for how to feed
the folder.

## New agent

With omp, **＋** opens **Find a project** with the keyboard ready. The list
narrows as you type, and `⏎` chooses the first match. The new agent opens on
the Mac when you send its first message. To use a new folder, choose
[**New project**](new-agent.md#new-project).

![The first message for a new project](../assets/screenshots/phone-new-agent-project.png)

The back arrow beside the message returns to the project list if you chose
a project there, or to the name if you chose **New project**. The back arrow
on **Find a project** closes the form. See
[Change folders or close the form](new-agent.md#change-folders-or-close-the-form)
for other cases.

## Projects on the phone

An agent opens in place in its [project card](projects-view.md) and folds
back to its line. A project's **＋** skips the project picker for a new
agent. You can also [resume a closed session](find-sessions.md) from its
project card.

![An open agent card inside its project card](../assets/screenshots/phone-projects-open.png)

In **Other**, **N repositories** folds the repository cards that
[Discovery](settings.md#spheres) finds and that have no agent. In
[**Edit spheres**](spheres-and-focus.md#edit-spheres), hold a project card or
a sphere's header to drag it. Fold the spheres first when moving a sphere
far up or down. The bottom bar changes with your picks.

![Two picked projects in Edit spheres on the phone](../assets/screenshots/phone-spheres-picks.png)

## Settings that matter on the phone

With [**Hide Tern top bar**](settings.md#phone) on, a swipe from the left
edge opens Tern's menu. Turn the phone upright first if it is on its side.

Notices such as **Busy, try again** appear below the cards.

Sheets have no **Close** button. Pull a sheet down by its top edge or tap
outside it to close it. You can pull the **Context** and **Model** sheets
from anywhere on them, unless their list is long enough to scroll.
[Known limits](../reference/limits.md#phone-layout-and-motion)
covers when a tap outside a sheet closes it.

**Settings › Alerts › Updates** shows the Mac's copy when you use it from
the iPhone. **Update** runs on the Mac and updates that copy. To update the
iPhone's own copy, use [Files](../install.md#update-or-remove-simul).

## On its side

Turning the phone sideways gives the open lane more room. Scroll inside an
open card to read it. The reply field stays in reach even when the header
scrolls out of view.

![An open Idle card with the phone on its side](../assets/screenshots/phone-side-idle.png)
