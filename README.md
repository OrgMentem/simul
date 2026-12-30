<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/logo/mark-dark.svg">
  <img src="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/logo/mark.svg" alt="Simul logo" width="72">
</picture>

# Simul

**Busy agents. Clear head.**

Forget your coding agents until it's your move. Simul brings you one at a time, the most urgent first.<br>See what it needs, answer, and the next one opens, at your desk or on your iPhone.

[Install](#install) · [Guide](https://github.com/OrgMentem/simul/blob/main/docs/index.md) · [On the iPhone](#clear-the-queue-from-your-iphone) · [What changed](CHANGELOG.md)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/readme/hero-dark.webp">
  <img src="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/readme/hero-light.webp" alt="Simul on the Mac with the lanes Needs you, Working and Idle. The open card, Move exports to the new schema, asks When should I run the migration? with the answers Tonight at 02:00, Migrate now and Dual-write. An iPhone in front shows the same card and answers." width="100%">
</picture>

<p align="center"><em>The same question on the Mac and on the iPhone.</em></p>

You are reading one agent's answer while three others stop: one has a question, one has failed and one is done. Finish what you are reading. Simul holds the others in a queue, and each card says what its agent needs or how its turn ended.

Simul is a plugin for [Tern](https://github.com/stencil-hq/tern), a terminal for the Mac, Windows and Linux with phone apps. It works with Claude Code, Codex, Copilot and other agents that you run there, and [does the most](#what-you-get-with-each-agent) with [omp](https://github.com/can1357/oh-my-pi), a coding agent.

## Less to hold in your head

| What you wonder | Where Simul keeps the answer |
| --- | --- |
| Who needs me, and why? | [**Needs you**](https://github.com/OrgMentem/simul/blob/main/docs/guide/agents-view.md#read-the-lanes) lists the agents that ask for something or have finished. Each card says [why it is there](https://github.com/OrgMentem/simul/blob/main/docs/decides/index.md) and can quote the request. |
| Which one first? | The one at the top. [The queue](https://github.com/OrgMentem/simul/blob/main/docs/decides/queue.md) puts agents first when a late reply is about to cost more. |
| What did I ask it to do? | With omp, the open card shows your prompt above the reply. |
| Is it stuck, or just slow? | With omp, a working card can show its [current step and to-dos](https://github.com/OrgMentem/simul/blob/main/docs/guide/agents-view.md#follow-a-working-turn), and warn when a step runs long. |
| How many of these are one job? | With omp, a lead agent and the workers it spawned share one card, a [crew](https://github.com/OrgMentem/simul/blob/main/docs/guide/crews.md). Workers put their task questions to the lead, so those do not come to you. |
| What about all the others? | Idle agents fold to one line each until you want them. |
| Where did that session go? | With omp, [**Find**](https://github.com/OrgMentem/simul/blob/main/docs/guide/find-sessions.md#find-closed-sessions) also matches closed sessions and can resume them. |

## Start at the top

The first card is the most urgent. A model provider keeps what an agent has read in a [prompt cache](https://github.com/OrgMentem/simul/blob/main/docs/decides/prompt-cache.md) for a limited time. A reply after that can cost much more. Simul puts expiring caches first, then warm ones. Within each group, the earliest deadline comes first. If deadlines match, the agent that has waited longer comes first. When both caches are unknown or both are cold, the reason comes first: an open question outranks a finished report.

## Answer without leaving the queue

Type a [reply](https://github.com/OrgMentem/simul/blob/main/docs/guide/replying.md) on the card itself. With omp 19 or later you can also [answer its questions](https://github.com/OrgMentem/simul/blob/main/docs/guide/dialogs.md) there: pick an option, fill in a form, or go through a deck of yes-or-no cards. When your answer moves the agent on, the next card in the lane opens.

Not ready to decide? While more than two minutes of cache time are left, [**Snooze**](https://github.com/OrgMentem/simul/blob/main/docs/reference/menus.md#change-an-agents-state) takes the card of a finished agent or an open question out of the queue and brings it back before the cache runs out.

You do not have to watch Simul either. From any pane, <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>J</kbd> [takes you to the next agent that needs you](https://github.com/OrgMentem/simul/blob/main/docs/guide/basics.md#jump-to-an-agent), and the same keys with <kbd>⇧</kbd> bring you back to the pane you left in that window. On Linux and Windows, use <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>J</kbd>. On the Mac, an optional [SketchyBar item and hotkey](https://github.com/OrgMentem/simul/blob/main/docs/guide/bar-and-hotkey.md) bring you to the queue from other apps.

## One part of your work at a time

[**Arena › Projects**](https://github.com/OrgMentem/simul/blob/main/docs/guide/projects-view.md) gathers the agents of each project on one card and sorts the cards into spheres: named sets of projects for the parts of your work or life. To stay with one project, type its name in **Find**, and both views narrow to it.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/readme/projects-dark.webp">
  <img src="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/readme/projects-light.webp" alt="Arena, Projects page: eight projects in three spheres, work, open-source and home, each card with a line for each agent and its state, such as decide, failed or dialog." width="100%">
</picture>

<p align="center"><em>Sixteen agents, eight projects, three spheres.</em></p>

Tell Simul which spheres belong to which Focus, and [**Follow Focus**](https://github.com/OrgMentem/simul/blob/main/docs/guide/spheres-and-focus.md#follow-the-focus) changes the view when your Mac's Focus changes. The rest is out of sight, but Simul does not lose it: a number beside the eye counts the cards in hidden spheres that need you.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/readme/focus-dark.webp">
  <img src="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/readme/focus-light.webp" alt="The same Projects page following the Focus called Work: only the work sphere and its four projects show, and the eye reads Work 2 for two agents out of view that need you." width="100%">
</picture>

<p align="center"><em>With a Work Focus on, only work shows. The 2 by the eye says that two cards elsewhere need you.</em></p>

On the Mac, Tern needs [permission to read the Focus](https://github.com/OrgMentem/simul/blob/main/docs/guide/spheres-and-focus.md#use-the-macs-focus). A focus file works without it, also on Linux and Windows.

## Clear the queue from your iPhone

Away from your desk, read, answer and take the next card with your thumb. With omp, you can also swipe through a deck of questions or open a new agent. The [phone layout](https://github.com/OrgMentem/simul/blob/main/docs/guide/phone.md) is made for one hand:

- Switch lanes at the bottom left. Tap the rail on the left to open a card.
- Tap the title above or below an open card to move to it.
- The reply field stays above the keyboard, and a deck takes the whole lane once you enter it.
- If Simul closes an agent without asking first, **Undo** stays in the bar for six seconds.

<p align="center">
  <img src="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/readme/phone-queue.webp" alt="iPhone showing Needs you: four cards with a question to decide, a dialog with a Show button, a failed turn and a finished report, above the bottom bar." width="32%">
  <img src="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/readme/phone-deck.webp" alt="iPhone with a swipe deck open on a security audit: the finding Path traversal in the font loader as a card, with buttons for undo, no, skip and yes." width="32%">
  <img src="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/readme/phone-projects.webp" alt="iPhone on the Projects page, grouped by sphere: each project card lists its agents with their state, such as decide, failed or to-do progress." width="32%">
</p>

<p align="center"><em>See why each agent waits, swipe right for yes and left for no, or find your agents by project.</em></p>

<p align="center">
  <img src="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/readme/phone-reply.webp" alt="iPhone screen at the height the keyboard leaves: the card Move exports to the new schema, with the draft Tonight works. Snapshot the old table first. and the send button in view." width="30%">
  <img src="https://raw.githubusercontent.com/OrgMentem/simul/main/docs/assets/readme/phone-side.webp" alt="iPhone on its side with Cut the nightly build time open: the turn failed with 529: Overloaded. The quick replies retry and go appear above the reply field." width="66%">
</p>

<p align="center"><em>Type with the question still in view, or turn the phone for more room.</em></p>

Your Mac still does the work, so leave a Tern window open on it. If a card says **Answer in its pane**, tap it to answer in the agent's pane.

## What you get with each agent

| | omp | Other coding agents in Tern |
| --- | --- | --- |
| A card with its state, and a jump to its pane | Yes | Yes |
| A reply from the card | Yes | Yes |
| A place in the queue by cache time | Reported or estimated | Estimated when Simul knows the model |
| Answer its questions on the card | omp 19 or later | In the pane |
| Send to a working agent at its next step or after the turn | Yes | No |
| What a finished turn asks of you, read by a model you choose | Yes | No |
| To-dos, current step and context use | Yes, with more detail from the omp feed | No |
| New agents, crews and closed sessions | Yes | No |

## Install

Simul needs **Tern 1.0.1 or later**. On the Mac, Linux and Windows, run these commands in a POSIX shell, such as Git Bash on Windows, with `git` and `tern` on `PATH`:

```sh
release_dir="$HOME/.local/share/simul-release"
git clone --depth 1 --branch release https://github.com/OrgMentem/simul.git "$release_dir" &&
  grep -q '^id = "simul"' "$release_dir/plugin.toml" &&
  tern plugin install "$release_dir"
```

Then **Show Simul** in Tern's palette opens Simul. The [install guide](https://github.com/OrgMentem/simul/blob/main/docs/install.md) covers checks, updates and removal.

- **On the iPhone**, put the release folder in [Tern's Plugins folder in Files](https://github.com/OrgMentem/simul/blob/main/docs/install.md#install-on-the-iphone).
- **With omp**, add the optional [omp feed](https://github.com/OrgMentem/simul/blob/main/docs/install.md#add-the-omp-feed) for more detail on each card.
- **Your data:** with omp, two features can send agent text to a model provider: the model that reads finished turns, which you can turn off, and the advice on how to reply to an agent whose cache has expired. Read [Privacy and data](https://github.com/OrgMentem/simul/blob/main/docs/reference/privacy.md) first.

## More

- The [guide](https://github.com/OrgMentem/simul/blob/main/docs/index.md) explains each view, and [Simul keys](https://github.com/OrgMentem/simul/blob/main/docs/reference/keys.md) lists the shortcuts.
- [Compatibility](https://github.com/OrgMentem/simul/blob/main/docs/reference/compatibility.md) says what works on each platform.
- [Contributing](https://github.com/OrgMentem/simul/blob/main/CONTRIBUTING.md) explains how to send a change.

## Why the name

In a [chess simul](https://github.com/OrgMentem/simul/blob/main/docs/concepts/name.md), one player walks around a circle of boards and makes a move at each one. Here, each agent is a board, and Simul shows you where it is your move.

## Licence

See the [MIT licence](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md).
Screenshots show Tern. The MIT licence does not cover Stencil's Tern interface or marks.
