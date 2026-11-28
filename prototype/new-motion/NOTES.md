# New-agent motion prototype (2026-11-28)

The user: "opening simul's new agent sheet looks quite janky (i'm viewing
mobile). how can you smooth and animate these changes to open/close and
back/forth between the new agent pages?"

Run: `prototype/new-motion/run` (sandbox `new-motion`, fixture, phone preset,
design A). `[` `]` switch 0 / A, `{` `}` the device.

## What was janky (design 0, frames at about 25 a second, phone preset)

- Open: the roster goes in one frame; the form fades up from nothing; the
  row turns from the toolbar into the search in one frame.
- Forward and back between the list, a new project's name and the message:
  a hard cut, no motion at all.
- Close: for the 200 ms the form sinks, the row is empty (the form's search
  left with the sheet and `has-new-form` still hides the toolbar); then the
  roster and the row pop back at full strength in one frame.

## Design A

- Open: the roster keeps its own layout under the rising form for
  `C.TIME.open_ms` (260 ms, `ui.opening`) and fades out (160 ms); the form
  lies over it (`position: absolute`) in exactly the room it has once open,
  so nothing moves when it settles. The row's search fades in.
- Pages: the page that comes in slides 28 px from its side (forward from the
  right, back from the left) and fades in over 280 ms; the field at the foot
  (the Mac's search or message, the phone's row) rises 10 px. A parity class
  makes each move a new animation, so a node that stays (the Mac's field)
  plays again.
- Close: `has-new-form` drops at once, so the roster and the toolbar row are
  back in their own layout from the first frame and fade in (220 ms) under
  the sinking form (180 ms).
- A form over a project page opens and leaves as before: the page comes back
  only after the exit, so the roster under it would only flash.
- Reduced motion: no fades or slides; what goes is gone at once.

## Proven (sandbox, Tern 0.9.37)

- The panel's rect while it lies over the roster equals its rect once open,
  at every preset: phone 402 × 874, typing 402 × 464, side 874 × 402, split
  760 × 900 and mac 1280 × 860 (`ctl tree`, polled through the rise and the
  sink). The row's height in `--ar-row-h` (48 px; 58 px at ≤ 640 px wide or
  ≤ 500 px high) matches top.css.
- Frame captures of open, forward, back and close in both designs:
  `~/@dev/tern-plugins/dev/review/2026-11-28-new-motion/simul.png` and
  `simul.mp4` (side by side, 4× slower).

## Not proven

- The phone presets are a Mac window in Tern's phone shell: not the iPhone's
  keyboard (the row's ＋ raises it as the form opens), its frame rate, or its
  CSS cache.
- `prefers-reduced-motion` cannot be switched in a sandbox.
- cold.css is out of `styles` for the room (the form never shows it).
