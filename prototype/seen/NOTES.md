# Seen and unseen markers on the bar

PROTOTYPE, throwaway. When a depiction wins, fold it into the bar and delete
this folder.

## Question

Agent Radar keeps an agent's marker on the SketchyBar pill after you look at it
(`radar.needs_you`: looking does not take an agent out of the queue). How should
the bar show which markers you have seen and which you have not?

## Run

    prototype/seen/run               # a new step every 6 s
    prototype/seen/run --pause       # step with the arrow keys
    prototype/seen/run stop          # removes rows that a crash left behind

Five rows appear under your bar on the built-in display, one depiction in each
row, all fed the same synthetic queue of seven agents. Each row is its own
SketchyBar instance (`arseen0` to `arseen4`), so your real bar, its items and
`attention.json` are not touched. The rows cover the top of the windows under
them until you quit. Keys: right or n next, left or p back, space pause, q, esc
or enter quit. The terminal prints the queue of each step: cache, line height
and seen.

| Row | Depiction | Seen marker | Unseen marker |
|---|---|---|---|
| 0 | now | as today | as today |
| A | hollow | outline in the marker's colour, no fill | filled line |
| B | dot | line only | white dot at the top of the pill, above the line |
| C | dim | line at 35 % opacity (a cold dot at 50 %) | full colour |
| D | split | past a thin rule, away from the notch | next to the notch |

Steps: (1) you are on quota in Tern, 3 seen and 4 unseen; (2) you jump to desk;
(3) you open notes; (4) you leave Tern, so the name goes back to the head;
(5) forge gets a new prompt and its marker goes; (6) forge finishes its turn and
comes back unseen.

The marker you are on keeps its white outline in every row; in A it has no
fill, because you have seen it.

## To fold in

- The export has no seen flag: a queue entry carries pane, project, title,
  state, deadline, ttl and since (`radar.luau`, the entries built from
  `radar.attention`). Add one to each entry.
- `radar.unseen` covers finished turns only (idle after working). A waiting
  agent needs the same test; `since[pane].looked` is already kept for every
  state spell.
- `radar.queue_key` and `radar.file_key` must include the flag, or the file is
  not written again when you look at an agent.
- The bar: the jq program in `sketchybar/plugins/agent_radar.sh` sets each
  marker; B also needs the item background declared in
  `sketchybar/items/agent_radar.sh`, and D a rule item.
- D reorders the markers, so the pill names the first unseen agent, not the
  head that Hyper+A goes to (step 6: D names radar while desk has 2 minutes
  left). Either the hotkey follows the new order, or the name stays the head.
- The Tern roster already marks an unseen finished turn with a "finished" badge
  (`window.luau`).

## Verdict

(fill in: which row, and why)
