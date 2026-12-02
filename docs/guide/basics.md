# Get started

Use Simul in Tern to see which agents need you. If you use an iPhone, see [Phone](phone.md).

## Jump to an agent

After you [install Simul](../install.md), follow these steps on the Mac, Linux or Windows. Use a project with a README for this exercise.

1. Open one coding agent in a Tern window with no other agents. Tern shows the agent's pane.
2. Choose **Show Simul** from Tern's palette. Tern shows Simul.
3. If the first-run tour opens, follow it or choose **Skip tour**. When it closes, you see the **Agents** view.

    If you see **Projects**, press `1` for **Agents**.
    Simul shows your agent on a card. The lanes group cards by state: **Working**, **Needs you**, and **Idle**.
    The [queue](../decides/queue.md) is the order of the cards in **Needs you**.
    The next and previous **Needs you** commands follow this order.

4. Select the agent's tab. Tern returns you to the agent's pane.
5. Ask the agent to read the project's README and explain what the project does. The agent starts a turn.
6. While the agent works, choose **Show Simul** from the palette. Tern returns you to the **Agents** view.
7. Select **Working**. The agent's card appears in this lane while the agent works.

    For a pane with no title, the card can use the program or project name.
    If the card has already left **Working**, go to step 9.
    If the card shows in **Idle**, read the reply in the agent's pane.
    To try the jump, turn [**Auto-dismiss reports**](settings.md#classifier) off for this exercise.
    Then repeat from step 4 with a new task.

8. Wait for the turn to end. With the default settings, the card moves to **Needs you** in this exercise.

    If you turn on **Auto-dismiss reports**, Simul can move a finished turn to **Idle**.
    See [Why an agent needs you](../decides/index.md) for the reasons an agent joins **Needs you**.

9. Select **Needs you**. You see the agent's card in the queue.

10. If the card is closed, click its header. The card opens and shows the reply.

    **Message unavailable · open the pane** means you need to read the reply in the agent's pane.

11. Choose **Jump to next agent that needs you** from the palette. Tern focuses the agent's pane.
12. Choose **Back to the pane before the jump** from the palette. Tern returns you to Simul.

## What to do next

- Read [The Agents view](agents-view.md) to learn what else the cards show.
- Use [Reply to an agent](replying.md) to send your next message from Simul.
- See [**Settings → Alerts**](settings.md#alerts) to choose banners or turn on **Arrival sound**.

See [Palette commands](../reference/palette.md) for other ways to jump.
