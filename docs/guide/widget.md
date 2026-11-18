# The widget

![The widget bar: Plugin segments, then the queue widget as a ring and as text](../assets/screenshots/widget.png)

Tern 0.9.17's widget bar can show `simul/queue` ("Simul: needs
you", `lib/widget.luau`). Place it with palette › **Edit widgets…**; a fresh
Tern has no widget bar until you place a widget. The status segments above
are unchanged, so each window can show the segments, the widget or both.

- **Text:** `4 need you · W3 dialog · 4m`: the queue's length, its head (the
  title's tag, else the clipped title) with the card's reason word, and the
  minutes left of the head's warm prompt cache (left out when the cache is
  cold or unknown). `· 2 failed` counts failed turns behind the head; a head
  whose own turn failed says `failed` as its reason. `All clear` when nothing
  needs you.
- **Styles:** `ring` (the default) and `text`. The ring is the head's warm
  cache life left: full just after its last request, empty when cold or
  unknown.
- **Tones:** `error` while any queued turn failed, else `warn` while anything
  needs you (a cache in its last quarter is in the queue, so it is warn too),
  `muted` when clear. `widget.css` fills the ring in the tone's colour (Tern
  fills plugin rings from `--wg-fill`, which only built-in widgets set).
- **Hover card:** on Tern 0.9.27 the card replaces the tooltip: up to 6
  agents as short `#n` rows (name, reason, compact cache) with a `Go to`
  button that focuses that agent, then the head's cache and lifetime, the
  queue order, the rest count, the working and idle counts, and what
  a click does. Rows fit Tern's 296 px popover, so long text is clipped.
  Older clients still read the tooltip below.
- **Tooltip:** two columns: the head, its cache and where the lifetime comes
  from, the queue order, up to 6 queued agents with reason and cache, the
  working and idle counts, and what a click does.
- **Click:** `plugin.simul.attention-head` (the head agent); with the
  queue empty, `plugin.simul.open`.

It counts this window's agents, as the segments do, and redraws with each
poll (every 3 s). `bash tools/shots.sh widget` takes `docs/assets/screenshots/widget.png` from
the fixture. Not proven: the Edit widgets flow itself (the sandbox places the
widget with `tern-sandbox --widgets`), real agents (only the fixture fed it),
and the iPhone, whose shell draws no widget bar.
