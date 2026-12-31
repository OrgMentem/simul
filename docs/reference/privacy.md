# Privacy and data

Check what Simul sends when you use the finished-turn classifier or reply to a cold agent.
Each feature can send agent text to a model provider. Each has its own controls.

## Finished-turn classifier

With omp, choose the model that reads finished turns in [**Settings › Replies › Classifier model**](../guide/settings.md#classifier).
Choose **Off** to use local phrase rules without sending a request.
Simul also uses phrase rules if omp cannot run, lacks a credential or returns no usable answer.

omp sends the request to the provider for the model you choose.
The request includes up to 20,000 characters of visible agent text, keeping the end.
It includes up to 2,000 characters of the prompt that began the turn.
If the model puts requests together, Simul can repeat the request with the first answer and a note asking the model to split them.

The same model also reads a working agent's newest text when the agent writes nothing more for 15 seconds, to find a [mid-turn request](../decides/index.md#requests-while-an-agent-works).
That request includes up to 400 characters of that text and up to 2,000 characters of the prompt that began the turn.
**Off** stops these requests too.

See [Why an agent needs you](../decides/index.md) for how Simul reads finished turns.

## Cold-return recommendations

With omp, [choose a plan before you send](../decides/prompt-cache.md#before-your-message) to skip the request for a reply.
If you have an eligible idle summary and no plan, Simul can request a recommendation when you first choose **Send**.
When Simul uses the cache-only choice, it sends no request.

The recommendation uses a TypeSafe decisions model through OpenRouter.
The request includes conversation from before the summary, which can include tool calls and results.
It also includes the summary, the last agent reply and your new message.

[**Ask about the summary**](../guide/settings.md#cold-cache) controls when Simul opens the drawer.
It does not turn the request off.
If your omp `judge` role names a model that does not support TypeSafe decisions, Simul uses only its local check.

See [How Simul recommends](../decides/prompt-cache.md#how-simul-recommends) for what Simul shows.

## Quota rings

Open the [Model panel](../guide/agents-view.md#model-panel-quota-role-and-effort) with the quota rings to run `omp usage`.
omp then asks your providers for your usage with the credentials it holds, unless it did so in the last few minutes.
It hides account names from Simul. Simul stores none of the answer.
With a fresh [quota file](quota-file.md), Simul does not run omp.

## Forge counts

Use [**Forge**](../guide/project-layers.md#forge) to see pull request and issue counts.
The layer sends repository identifiers to GitHub through `gh`.
For Forgejo or Gitea, it sends them to that host with the configured token.
It does not send agent conversations.

## Update check

Turn off [**Check for updates**](../guide/settings.md#alerts) to stop the daily check.
Once a day, and when you choose **Check now**, Simul asks GitHub for the version tags of the public Simul repository.
It sends one anonymous Git request with no credentials, no settings and no data about you or your agents.
GitHub can see your network address, as for any download.

Only when a new version exists, Simul sends an anonymous HTTPS GET to `raw.githubusercontent.com` for that version's public changelog.
GitHub sees the version Simul asks for, your network address and the time of the request.
Simul sends no credentials and no data about you or your agents.

**Update** downloads the release from the same public repository.
If you turn on **Install updates automatically**, Simul can also download and install minor and patch versions without asking each time.

## Messages between hosts

[**Messages between hosts**](../guide/settings.md#agents) is off by default.
When it is on, each host that your windows show gets the title, folder, state
and session ID of the agents on this computer, and the messages that agents
send there. They travel over Tern's connection to that host. Simul saves
the list of agents in `remote/peers/` and incoming messages in `inbox/` in the
receiving host's feed folder.

## Kit source updates

For each source that you added to [Kit](../guide/kit.md), Kit asks its Git host for a new version once a day and downloads it.
The host can see your network address. Kit uses your Git login only for a source where you chose **Use my Git login**.
The credential helpers that you approve there run with your home folder and can read the files in it.
See [the limits](limits.md#kits-git-login).
**Off** under **Updates** in the source's details stops this check.

## Local files

Check these files to see what Simul keeps or reads on your device.

- The optional [omp feed](../install.md#add-the-omp-feed) writes status files
  to `~/.omp/run/simul/` unless you set `SIMUL_FEED_DIR`. While an omp `ask`
  dialog waits, the feed can save its full form to `<session>.ask` in the same folder.
  The file permissions give the owner read and write access only (`0600`).
  The feed removes the file when the dialog ends.
  The status files hold prompt and reply text.
  For the rewind on the card, `<session>.outline` holds the text of up to
  60 turns: messages from you and from other agents, omp's answers and a line
  from each compaction summary.
  For the [conversation in an open card](../guide/agents-view.md#read-the-whole-conversation),
  the folder `history/<session>/` holds the text of its messages and answers, and
  the steps that you opened. Simul writes it from omp's session file when you open
  the card, and earlier for an agent that another agent wrote to. For an omp on
  another host, that folder is on that host.
  The feed removes a session's files when omp closes it.
  After a crash, the next omp that starts removes the files.
- For each running omp, the feed keeps a file in `questions/` in the same
  folder, with the same permissions. It holds omp's open questions, including
  the preset answers of a form and the text of a tool call that waits for your
  approval, with named secrets as placeholders. It also holds what became of
  the last 64 questions, without your answers. A form with a password field
  leaves only its kind and title. omp removes the file when it closes; after a
  crash, the next omp that starts removes it.
- Tern keeps answers that you have not sent, except passwords, in the saved
  state of the Simul pane. **Submit** types the answers to a recorded question
  into omp's pane, and no Simul file holds them.
- Messages between agents, and the first prompt of a spawned agent, wait in
  `inbox/` in the feed folder. The receiving omp removes a message when it takes it.
  If nobody takes a message, omp can remove it after 24 hours, when it next starts.
- Tern keeps Simul's state in its key-value store and in `store-*.json` files
  in Simul's plugin data folder. This state includes prompt and agent reply text,
  reasons why an agent needs you, conversation turns from the rewind page,
  queued sends, session titles and folder paths.
  Simul replaces these values as your agents change.
  A `store-*.json` value can keep its previous version until the next change.
  When you close the Simul pane, Simul removes its queued sends, agent list and rewind turns.
  Simul drops a closed session from the recent list after 24 hours.
- Tern keeps your unsent replies in the saved state of the Simul pane.
  A queued or unconfirmed send stays there until its result arrives.
  A sent reply can stay there with your next draft to the same agent,
  until you send another reply or close the agent from Simul.
- A send or first prompt that is too long for the key-value store goes to
  `outbox/send-*.txt` in Simul's plugin data folder.
  Simul removes the file when it is done with the send.
  If a file stays behind, Simul removes it after one day, at the next long send.
- Pasted images, long pasted texts and images taken from Simul's inbox go to
  a private `simul` folder in your temporary folder. The name can end in the numeric ID of your account.
  Simul does not delete these files. They stay until you or your system removes them.
- To list your projects, Simul keeps project and checkout paths, branches and
  session file paths in `project-inventory.json` and `project-inventory-last.json`
  in `~/.cache/simul/`, or in `simul/` under `XDG_CACHE_HOME`.
  The path of a removed folder stays while an omp session file names it.
- While a Git view shows a repository, Simul reads the times and file paths in
  `changes.jsonl`, the change log omp keeps for each open session, to
  [name the agent that changed each file](../guide/agents-view.md#see-which-agent-changed-a-file).
  It does not read the text of the changes, and it keeps nothing on disk.
- Find for closed sessions reads local omp session files. See
  [Find and resume sessions](../guide/find-sessions.md) for what it matches
  and [Known limits](limits.md#find-and-project-history) for what it indexes.
  Simul keeps an index with each session's folder, title and the start of its
  first prompt in `closed-sessions.json`, in `~/Library/Caches/simul/` on the
  Mac and `~/.cache/simul/` elsewhere.
- The [bar export](../guide/bar-and-hotkey.md) includes queue titles, project
  names and cache state. See that guide for the path and file format.
- The cold-return log at `~/.local/share/simul/cold-offers.jsonl` records
  `offer` and `choice` events. It contains no message or transcript text.
- Tern keeps `new-agent-picks.jsonl` in Simul's plugin data folder. It keeps
  up to 1,000 records of when you opened an agent and how you chose its project
  in **New agent**. A record can include the project's position in the list,
  the number of projects shown and whether the form highlighted the first project.
  It stores no folder paths or message text.
- To show a project's [own logo](../guide/project-page.md#the-logo-that-simul-finds),
  Simul looks for image files in the project's folder. It keeps the folder's
  path and the image's path in `found-logos.json` in its plugin data folder.
  Nothing leaves your computer.
