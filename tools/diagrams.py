#!/usr/bin/env python3
"""Draw the diagrams of docs/decides/ (How Simul decides).

Writes docs/assets/diagrams/<name>.svg and docs/stylesheets/diagrams.css.
Run from the plugin folder: python3 tools/diagrams.py

Each SVG carries the light tokens and a `prefers-color-scheme: dark` block, so
it reads on its own (GitHub, an image viewer). diagrams.css gives the same
tokens for each site palette (`data-md-color-scheme` on <html>), with more
weight than the SVG's own rules, so the site's light/dark toggle wins when a
page inlines the SVG with pymdownx.snippets (`--8<--`), as zotio's docs do.

Only the standard library: the boxes take the sizes written here, and
`check_fit` warns when a line looks wider than its box (an estimate; look at
the drawing in a browser).
"""

from __future__ import annotations

import os
import sys
from html import escape

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT_SVG = os.path.join(ROOT, "docs", "assets", "diagrams")
OUT_CSS = os.path.join(ROOT, "docs", "stylesheets", "diagrams.css")

# The palette. `sig` signals, `cls` the classifier, `rule` the phrase rules,
# `ask` `step` `wait` the request groups (the card's tones in the multicolour
# palette are other colours; these only tell the groups apart on a page),
# `queue` the queue, `card` what the card draws, `in` plain facts.
KINDS = ("in", "sig", "cls", "rule", "ask", "step", "wait", "queue", "card")
TOKENS = {
    "light": {
        "canvas": "#fbfcfe", "surface": "#ffffff", "border": "#d7dee9",
        "text-strong": "#1e2a44", "text-body": "#33415c", "text-muted": "#64748b",
        "arrow": "#56637a", "arrow-muted": "#a3adbd",
        "in-bg": "#ffffff", "in-line": "#b8c2d3", "in-text": "#1e2a44",
        "sig-bg": "#eef2f7", "sig-line": "#7b8798", "sig-text": "#334155",
        "cls-bg": "#eef0ff", "cls-line": "#5b55e0", "cls-text": "#312e81",
        "rule-bg": "#fdecef", "rule-line": "#c2546a", "rule-text": "#7f1d2d",
        "ask-bg": "#fdf3d8", "ask-line": "#c08a0b", "ask-text": "#6b4e0a",
        "step-bg": "#e3f4f2", "step-line": "#13917f", "step-text": "#0b4f49",
        "wait-bg": "#f1f3f6", "wait-line": "#98a2b3", "wait-text": "#4b5563",
        "queue-bg": "#f3ecfd", "queue-line": "#8150e6", "queue-text": "#4c1d95",
        "card-bg": "#e7f6ed", "card-line": "#1f8a4c", "card-text": "#14532d",
    },
    "dark": {
        "canvas": "#12161f", "surface": "#1b2230", "border": "#2c3647",
        "text-strong": "#eaeef6", "text-body": "#c6cfdd", "text-muted": "#8b98ac",
        "arrow": "#a3afc4", "arrow-muted": "#566177",
        "in-bg": "#1b2230", "in-line": "#3f4b61", "in-text": "#eaeef6",
        "sig-bg": "#1d2431", "sig-line": "#8b98ac", "sig-text": "#d5dce8",
        "cls-bg": "#1d2036", "cls-line": "#8b8cf8", "cls-text": "#c7d2fe",
        "rule-bg": "#351a21", "rule-line": "#e27a8c", "rule-text": "#f6c9d1",
        "ask-bg": "#322b12", "ask-line": "#d9ab35", "ask-text": "#f0e0ad",
        "step-bg": "#102e2b", "step-line": "#3cc2b3", "step-text": "#b6efe8",
        "wait-bg": "#1f2531", "wait-line": "#7d889b", "wait-text": "#c6cfdd",
        "queue-bg": "#251d39", "queue-line": "#a78bfa", "queue-text": "#ddd0fe",
        "card-bg": "#15301f", "card-line": "#4ade80", "card-text": "#bbf7d0",
    },
}

SANS = "ui-sans-serif, system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif"
MONO = "ui-monospace, SFMono-Regular, Menlo, Consolas, monospace"


def tokens_css(scheme: str, indent: str) -> str:
    return "\n".join(f"{indent}--{k}: {v};" for k, v in TOKENS[scheme].items())


def style_block() -> str:
    """The rules every diagram carries, scoped to `.simul-diagram`: an
    inlined SVG's <style> applies to the whole page."""
    kinds = "\n".join(
        f"      .simul-diagram .n-{k} > rect {{ fill: var(--{k}-bg); stroke: var(--{k}-line); }}\n"
        f"      .simul-diagram .n-{k} > .h {{ fill: var(--{k}-text); }}"
        for k in KINDS
    )
    return f"""    <style>
      .simul-diagram {{
{tokens_css("light", "        ")}
      }}
      @media (prefers-color-scheme: dark) {{
        .simul-diagram {{
{tokens_css("dark", "          ")}
        }}
      }}
      .simul-diagram .canvas {{ fill: var(--canvas); stroke: var(--border); }}
      .simul-diagram text {{ font-family: {SANS}; fill: var(--text-body); font-size: 12.5px; }}
      .simul-diagram .title {{ font-size: 20px; font-weight: 700; fill: var(--text-strong); }}
      .simul-diagram .sub {{ font-size: 13px; fill: var(--text-muted); }}
      .simul-diagram .h {{ font-size: 14px; font-weight: 650; }}
      .simul-diagram .m {{ font-family: {MONO}; font-size: 11.5px; }}
      .simul-diagram .muted {{ fill: var(--text-muted); }}
      .simul-diagram .strong {{ fill: var(--text-strong); font-weight: 600; }}
      .simul-diagram .q > rect {{ fill: var(--surface); stroke: var(--arrow); stroke-dasharray: 4 3; }}
      .simul-diagram .q > text {{ fill: var(--text-strong); font-weight: 600; }}
      .simul-diagram .flow {{ fill: none; stroke: var(--arrow); stroke-width: 1.6; stroke-linejoin: round; }}
      .simul-diagram .flow.dim {{ stroke: var(--arrow-muted); stroke-dasharray: 5 4; }}
      .simul-diagram .tag > rect {{ fill: var(--canvas); stroke: var(--border); }}
      .simul-diagram .tag > text {{ font-size: 11.5px; fill: var(--text-muted); }}
      .simul-diagram .head {{ fill: var(--arrow); }}
      .simul-diagram .head.dim {{ fill: var(--arrow-muted); }}
      .simul-diagram .rule {{ stroke: var(--border); stroke-width: 1; }}
{kinds}
    </style>"""


def width_of(text: str, size: float, mono: bool = False) -> float:
    """An estimate of a line's width in px (system-ui is about 0.55 em a
    character on average, a monospace 0.6 em)."""
    return len(text) * size * (0.6 if mono else 0.55)


def spans(line: str) -> str:
    """A line with `code` spans as monospace tspans, escaped."""
    out = []
    parts = line.split("`")
    for i, part in enumerate(parts):
        if part == "":
            continue
        if i % 2 == 1:
            out.append(f'<tspan class="m">{escape(part)}</tspan>')
        else:
            out.append(escape(part))
    return "".join(out)


def plain(line: str) -> str:
    return line.replace("`", "")


class Diagram:
    def __init__(self, name: str, width: int, height: int, title: str, sub: str, desc: str):
        self.name, self.w, self.h = name, width, height
        self.title, self.sub, self.desc = title, sub, desc
        self.items: list[str] = []
        self.warnings: list[str] = []

    def add(self, s: str) -> None:
        self.items.append(s)

    def check_fit(self, what: str, line: str, room: float, size: float) -> None:
        mono_len = sum(len(p) for i, p in enumerate(line.split("`")) if i % 2 == 1)
        est = width_of(plain(line), size) + mono_len * size * 0.05
        if est > room:
            self.warnings.append(f"{self.name}: {what!r} line {plain(line)!r} ~{est:.0f}px > {room:.0f}px")

    def text(self, x: float, y: float, line: str, cls: str = "", anchor: str = "start") -> None:
        c = f' class="{cls}"' if cls else ""
        a = f' text-anchor="{anchor}"' if anchor != "start" else ""
        self.add(f'<text x="{x:g}" y="{y:g}"{c}{a}>{spans(line)}</text>')

    def box(self, x: float, y: float, w: float, h: float, kind: str, head: str, lines: tuple | list = (), center: bool = False, gap: float = 17) -> None:
        """A node: its kind's fill and line, a bold head, then body lines."""
        assert kind in KINDS, kind
        parts = [f'<g class="n-{kind}">', f'<rect x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}" rx="10" stroke-width="1.5"/>']
        tx = x + w / 2 if center else x + 14
        anchor = ' text-anchor="middle"' if center else ""
        head_y = y + 22 if lines else y + h / 2 + 5
        parts.append(f'<text class="h" x="{tx:g}" y="{head_y:g}"{anchor}>{spans(head)}</text>')
        self.check_fit(head, head, w - 24, 14)
        for i, line in enumerate(lines):
            cls = ""
            if line.startswith("~"):
                line, cls = line[1:], ' class="muted"'
            elif line.startswith("!"):
                line, cls = line[1:], ' class="strong"'
            parts.append(f'<text x="{tx:g}" y="{y + 42 + i * gap:g}"{anchor}{cls}>{spans(line)}</text>')
            self.check_fit(head, line, w - 24, 12.5)
        if 42 + (len(lines) - 1) * gap + 10 > h and lines:
            self.warnings.append(f"{self.name}: box {head!r} holds {len(lines)} lines in {h}px")
        parts.append("</g>")
        self.add("".join(parts))

    def question(self, x: float, y: float, w: float, h: float, line: str) -> None:
        """A decision: a dashed pill with its question."""
        self.add(f'<g class="q"><rect x="{x:g}" y="{y:g}" width="{w:g}" height="{h:g}" rx="{h / 2:g}" stroke-width="1.4"/>'
                 f'<text x="{x + w / 2:g}" y="{y + h / 2 + 4.5:g}" text-anchor="middle">{spans(line)}</text></g>')
        self.check_fit("question", line, w - 20, 12.5)

    def tag(self, cx: float, cy: float, line: str) -> None:
        """A small label on a line (yes, no, 0, 1, 2+ …)."""
        w = width_of(plain(line), 11.5) + 14
        self.add(f'<g class="tag"><rect x="{cx - w / 2:g}" y="{cy - 9:g}" width="{w:g}" height="18" rx="9"/>'
                 f'<text x="{cx:g}" y="{cy + 4:g}" text-anchor="middle">{spans(line)}</text></g>')

    def arrow(self, *pts: tuple[float, float], dim: bool = False, head: bool = True) -> None:
        """A line through `pts`, its arrow head at the last point."""
        d = "M " + " L ".join(f"{x:g} {y:g}" for x, y in pts)
        cls = "flow dim" if dim else "flow"
        self.add(f'<path class="{cls}" d="{d}"/>')
        if head:
            (x1, y1), (x2, y2) = pts[-2], pts[-1]
            self.add(self.head(x1, y1, x2, y2, dim))

    @staticmethod
    def head(x1: float, y1: float, x2: float, y2: float, dim: bool) -> str:
        # A filled triangle 9 px long at (x2, y2), along the last segment.
        import math
        a = math.atan2(y2 - y1, x2 - x1)
        l, s = 9.0, 4.5
        bx, by = x2 - l * math.cos(a), y2 - l * math.sin(a)
        px, py = -math.sin(a) * s, math.cos(a) * s
        cls = "head dim" if dim else "head"
        return f'<path class="{cls}" d="M {x2:.1f} {y2:.1f} L {bx + px:.1f} {by + py:.1f} L {bx - px:.1f} {by - py:.1f} Z"/>'

    def svg(self) -> str:
        body = "\n    ".join(self.items)
        return f"""<svg class="simul-diagram" xmlns="http://www.w3.org/2000/svg" width="{self.w}" height="{self.h}" viewBox="0 0 {self.w} {self.h}" role="img" aria-labelledby="{self.name}-title {self.name}-desc">
  <title id="{self.name}-title">{escape(self.title)}</title>
  <desc id="{self.name}-desc">{escape(self.desc)}</desc>
  <defs>
{style_block()}
  </defs>
  <rect class="canvas" x="1" y="1" width="{self.w - 2}" height="{self.h - 2}" rx="16" stroke-width="1"/>
  <text class="title" x="32" y="44">{escape(self.title)}</text>
  <text class="sub" x="32" y="66">{spans(self.sub)}</text>
  <g>
    {body}
  </g>
</svg>
"""


# Diagrams -------------------------------------------------------------------


def overview() -> Diagram:
    d = Diagram("overview", 960, 720, "From a finished turn to the card",
                "Simul reads each turn once and keeps one reason. The queue, the marks and the quick bar all read it.",
                "The inputs (pane state, turn facts, the turn's text) feed signals, the classifier or the phrase rules, "
                "which give one reason; the queue, the marks on the reply and the quick-reply bar read that reason.")
    # Inputs.
    d.box(32, 96, 196, 78, "in", "Pane state", ["`waiting_input`, not drawn", "~Tern's list, every 3 s"])
    d.box(32, 186, 196, 78, "in", "Turn facts", ["a blocked to-do, a dialog", "~the transcript or the feed"])
    d.box(32, 276, 196, 78, "in", "The turn's text", ["the opening, the agent's text", "~at most 20 000 characters"])
    # Sources.
    d.box(268, 96, 206, 78, "sig", "Signals", ["not drawn, dialog, waiting,", "failed, handoff, blocked"])
    d.box(268, 186, 206, 78, "cls", "Classifier", ["one model call per turn", "~`@smol` unless you choose"])
    d.box(268, 276, 206, 78, "rule", "Phrase rules", ["classifier off, or no answer", "~asks, awaits, offers, done"])
    d.arrow((228, 135), (268, 135))
    d.arrow((228, 216), (248, 216), (248, 150), (268, 150))
    d.arrow((228, 315), (248, 315), (248, 225), (268, 225))
    d.arrow((371, 264), (371, 276), dim=True)
    d.tag(415, 270, "no answer")
    # The reason.
    d.box(514, 96, 414, 258, "in", "The reason (one per turn)", [
        "!`kind`  asks · awaits · done · offers · dialog · failed · …",
        "!`source`  signal · classifier · rules",
        "!`need`  the main request's words (the card's sentence)",
        "!`requests`  from the classifier only, at most 6, each:",
        "   `kind` → group: ask · step · wait",
        "   `quote` the agent's words · `need` yours to do",
        "   `answer` yes_no · choice · several · open",
        "   `options` · `recommended` · `only_user`",
        "~   `required`: asked for, read by nothing (0.186.0)",
        "~   the kinds' `blocks` shares: read by nothing",
    ])
    d.arrow((474, 135), (514, 135))
    d.arrow((474, 225), (514, 225))
    d.arrow((474, 315), (514, 315))
    # The bus to the three readers.
    d.arrow((721, 354), (721, 386), head=False)
    d.add('<path class="flow" d="M 174 386 L 778 386"/>')
    for x in (174, 476, 778):
        d.arrow((x, 386), (x, 412))
    d.box(32, 412, 284, 150, "queue", "Lane and queue order", [
        "needs you · working · idle",
        "order: the cache clock first, then",
        "the reason's weight, then the wait",
        "~reads: `kind`, the main request's group",
        "~(an ask weighs 2, a step or wait 3)",
    ])
    d.box(334, 412, 284, 150, "card", "Marks on the reply", [
        "an ask: a highlight, numbered (2+)",
        "a step: a quiet underline",
        "a wait: no mark",
        "~reads: group, `quote`, `need`,",
        "~`answer`, `options`, `only_user`",
    ])
    d.box(636, 412, 292, 150, "card", "Quick-reply bar", [
        "one ask: yes, no, its options, done",
        "two or more: the ask button's count",
        "no ask: keep going",
        "~reads: group, `answer`, `options`,",
        "~`recommended`",
    ])
    # The groups.
    d.add('<line class="rule" x1="32" y1="596" x2="928" y2="596"/>')
    d.text(32, 624, "The request groups", "strong")
    d.box(32, 640, 280, 56, "ask", "Ask", ["decide · tell · sign in"])
    d.box(328, 640, 330, 56, "step", "Step", ["check · run · change · use · contact"])
    d.box(674, 640, 254, 56, "wait", "Wait", ["wait or refrain"])
    return d


def classifier() -> Diagram:
    d = Diagram("classifier", 960, 940, "When and how the classifier runs",
                "In the host half, once per finished turn of each pane. Its answer becomes the turn's reason.",
                "A finished turn passes three checks (a blocked to-do, a turn already read or not readable, the setting off), "
                "then one model call through omp; the answer is checked and becomes asks, awaits or done; "
                "a failed or empty answer falls back to the phrase rules.")
    X, W = 32, 420
    cx = X + W / 2
    d.box(X, 92, W, 62, "in", "A turn ends", ["the host reads the pane's transcript (or omp's feed)"])
    d.arrow((cx, 154), (cx, 174))
    d.question(X, 174, W, 34, "A to-do is blocked?")
    d.arrow((X + W, 191), (520, 191))
    d.tag(486, 191, "yes")
    d.box(520, 166, 408, 50, "sig", "blocked (a signal), no model call", [])
    d.arrow((cx, 208), (cx, 228))
    d.question(X, 228, W, 34, "Read already, a dialog open, no final text?")
    d.arrow((X + W, 245), (520, 245))
    d.tag(486, 245, "yes")
    d.box(520, 222, 408, 50, "wait", "no reason yet: the card says finished", [])
    d.arrow((cx, 262), (cx, 282))
    d.question(X, 282, W, 34, "The classifier model is `off`?")
    d.arrow((X + W, 299), (520, 299))
    d.tag(486, 299, "yes")
    d.arrow((cx, 316), (cx, 336))
    d.box(X, 336, W, 96, "in", "Build the input", [
        "the opening message (context only; from you or an agent)",
        "each visible text block, after what came before it",
        "~the end kept, at most 20 000 characters",
    ])
    d.arrow((cx, 432), (cx, 452))
    d.box(X, 452, W, 96, "cls", "One model call", [
        "`tools/classify.sh` → `omp auth-gateway stdio`",
        "model: your setting (`@smol`), reasoning low",
        "~4 000 tokens; 14 s for omp, 20 s in all",
    ])
    d.arrow((cx, 548), (cx, 568))
    d.question(X, 568, W, 34, "JSON with valid requests or waits?")
    d.arrow((X + W, 585), (490, 585), (490, 330), (520, 330))
    d.tag(468, 585, "no")
    d.arrow((cx, 602), (cx, 622))
    d.box(X, 622, W, 112, "cls", "Read the answer", [
        "at most 6 requests, in the model's order",
        "a quote not in the input stays, with no words",
        "category 1–9 → kind; `answer` one of four words",
        "`options` only for a pick, two or more; `recommended`",
    ])
    d.arrow((cx, 734), (cx, 754))
    d.question(X, 754, W, 34, "A pick that folds a list of questions?")
    d.arrow((X + W, 771), (520, 771))
    d.tag(486, 771, "yes")
    d.box(520, 748, 408, 62, "cls", "Ask once more", ["keep the answer that has more requests"])
    # The second answer joins the flow.
    d.arrow((724, 810), (724, 822), (250, 822))
    d.arrow((cx, 788), (cx, 848))
    d.box(X, 848, 132, 66, "ask", "asks", ["requests"])
    d.box(X + 144, 848, 132, 66, "wait", "awaits", ["only waits"])
    d.box(X + 288, 848, 132, 66, "in", "done", ["nothing asked"])
    d.arrow((X + W, 881), (520, 881))
    d.box(520, 848, 408, 66, "in", "Kept per pane and turn (`turns_v2`)", [
        "a reload reuses it; the pane's next turn replaces it",
    ])
    # The phrase rules.
    d.box(520, 292, 408, 220, "rule", "Phrase rules (source rules)", [
        "the last 60 sentences of the turn, newest first:",
        "a question, “do you want”, “should I”, “shall I”",
        "or a leading “which” → asks",
        "“handed”, “sent” or “delegated”, with “wait” and",
        "“reply”, “answer” or “result” → awaits",
        "“let me know”, “if you want”, “if you agree”,",
        "“I can start”, “for you to review” → offers",
        "else → done",
        "~after a failed call, omp is skipped for 10 min",
    ])
    # The rules' reason is kept the same way.
    d.arrow((928, 402), (944, 402), (944, 881), (928, 881))
    return d


def queue() -> Diagram:
    d = Diagram("queue", 960, 800, "Lanes and the needs-you order",
                "Every 3 s the window places each agent in one lane, then orders the needs-you lane by what waiting costs.",
                "Lane: crew placement, dismissed, needs you (waiting for input, not drawn, a finished turn), working, idle. "
                "The needs-you order: cache clock rank, then the cache deadline (ranks 1 and 2) or the reason's weight "
                "(ranks 3 and 4), then the longest wait, then the pane.")
    X, W = 32, 400
    cx = X + W / 2
    d.text(X, 104, "Which lane", "strong")
    d.box(X, 116, W, 50, "in", "Each poll (every 3 s)", [])
    d.arrow((cx, 166), (cx, 184))
    d.question(X, 184, W, 34, "Placed by a crew link?")
    d.arrow((cx, 218), (cx, 236))
    d.tag(cx + 18, 227, "no")
    d.question(X, 236, W, 34, "Dismissed (or snoozed)?")
    d.arrow((cx, 270), (cx, 288))
    d.tag(cx + 18, 279, "no")
    d.question(X, 288, W, 34, "Waiting for input, not drawn, or a turn ended?")
    d.arrow((cx, 322), (cx, 340))
    d.tag(cx + 18, 331, "no")
    d.question(X, 340, W, 34, "Working?")
    d.arrow((cx - 100, 374), (cx - 100, 400))
    d.tag(cx - 82, 387, "yes")
    d.arrow((cx + 100, 374), (cx + 100, 400))
    d.tag(cx + 118, 387, "no")
    d.box(X, 400, 190, 92, "in", "Working", ["the longest working", "first"])
    d.box(X + 210, 400, 190, 92, "wait", "Idle", ["warm caches by deadline,", "then cold ones, newest", "first"])
    d.box(X, 512, W, 96, "sig", "A crew link places it", [
        "an awaits edge: working, under the agent it waits on",
        "a handoff nobody took: needs you, “not started”",
        "a reply that never came: needs you, “unanswered”",
    ])
    d.arrow((X, 201), (16, 201), (16, 560), (X, 560))
    d.tag(16, 380, "yes")
    d.box(X, 628, W, 62, "wait", "Idle lane, with its needs-you header", ["a snooze or a dismissal keeps the card's reason"])
    d.arrow((X + W, 253), (452, 253), (452, 659), (X + W, 659))
    d.tag(452, 450, "yes")
    # The order.
    RX, RW = 492, 436
    d.text(RX, 104, "The needs-you order (`simul.queue_before`)", "strong")
    d.arrow((X + W, 305), (472, 305), (472, 141), (RX, 141))
    d.tag(472, 225, "yes")
    d.box(RX, 116, RW, 50, "queue", "Needs you: sorted by these keys, in turn", [])
    d.arrow((RX + RW / 2, 166), (RX + RW / 2, 184))
    d.box(RX, 184, RW, 96, "queue", "1. The cache clock's rank", [
        "expiring (its last quarter) 1 · warm 2",
        "unknown 3 · cold 4",
        "~the prompt cache's time to live by vendor, or measured",
    ])
    d.arrow((RX + 103, 280), (RX + 103, 298))
    d.arrow((RX + 333, 280), (RX + 333, 298))
    d.box(RX, 298, 206, 76, "queue", "2a. Ranks 1–2", ["the earliest deadline", "first"])
    d.box(RX + 230, 298, 206, 76, "queue", "2b. Ranks 3–4", ["the reason's weight,", "lowest first (below)"])
    d.arrow((RX + 103, 374), (RX + 103, 392))
    d.arrow((RX + 333, 374), (RX + 333, 392))
    d.box(RX, 392, RW, 50, "queue", "3. The longest wait, then 4. the lowest pane", [])
    d.box(RX, 462, RW, 160, "in", "The reason's weight (`IMPORTANCE`)", [
        "!1  not drawn · dialog · waiting",
        "!2  asks",
        "!3  offers",
        "!4  blocked · failed",
        "!5  not started · unanswered · awaits",
        "!6  done · finished",
    ])
    d.arrow((RX + RW, 336), (944, 336), (944, 542), (RX + RW, 542), dim=True)
    d.box(RX, 642, RW, 116, "ask", "A classified turn weighs by its main request", [
        "the first request of the earliest group:",
        "decide › tell › sign in › step › wait",
        "an ask → asks (2); a step or a wait → offers (3)",
        "~`required` plays no part, here or on the card",
    ])
    return d


def marks() -> Diagram:
    d = Diagram("marks", 960, 880, "Marks on the reply (0.186.0)",
                "The open card marks each request of a classified turn where the reply says it, word for word.",
                "Each request goes by its group: a wait gets no mark; an ask is a highlight, numbered among the asks when there "
                "are two or more, listed in the tray when the reply does not hold its words; a step is a quiet underline with "
                "Problem and You do it. A choice writes one line into the reply field.")
    d.box(32, 92, 896, 62, "in", "Each request of a classified turn", [
        "~marks on (the setting), the classifier on, the agent idle, the card open",
    ])
    d.arrow((480, 154), (480, 174))
    d.question(330, 174, 300, 34, "Its group?")
    # Branches.
    d.arrow((330, 191), (170, 191), (170, 232))
    d.tag(250, 191, "ask")
    d.arrow((630, 191), (788, 191), (788, 232))
    d.tag(709, 191, "step")
    d.arrow((480, 208), (480, 232))
    d.tag(480, 220, "wait")
    # Wait.
    d.box(374, 232, 212, 92, "wait", "No mark", ["not on the card at all;", "~the queue still reads it", "~(as the main request)"])
    # Ask column.
    AX, AW = 32, 300
    d.box(AX, 232, AW, 62, "ask", "decide · tell · sign in", ["~required or not, it counts"])
    d.arrow((AX + AW / 2, 294), (AX + AW / 2, 312))
    d.question(AX, 312, AW, 34, "Its quote in the reply?")
    d.arrow((AX + 70, 346), (AX + 70, 372))
    d.tag(AX + 92, 359, "yes")
    d.arrow((AX + 230, 346), (AX + 230, 372))
    d.tag(AX + 250, 359, "no")
    d.box(AX, 372, 140, 128, "ask", "Highlight", ["its group's tone", "a number when", "the turn asks 2+", "in ← n of N →"])
    d.box(AX + 160, 372, 140, 128, "ask", "In the tray", ["the ask button", "opens it (or", "Pick some…)"])
    d.arrow((AX + 70, 500), (AX + 70, 520))
    d.box(AX, 520, AW, 168, "ask", "A tap: its answers", [
        "yes or no: Yes · No · Write",
        "a pick: each option (★ the one it",
        "   recommends) · Your call · Advise me · Write",
        "which of these: toggles · Write",
        "open: Write · Your call · Later",
        "tell: Answer · Your call (if it could) · Later",
        "sign in: Done · Later",
    ])
    # Step column.
    SX, SW = 628, 300
    d.box(SX, 232, SW, 62, "step", "check · run · change · use · contact", ["~never counts, never takes the bar"])
    d.arrow((SX + SW / 2, 294), (SX + SW / 2, 312))
    d.question(SX, 312, SW, 34, "Its quote in the reply?")
    d.arrow((SX + 70, 346), (SX + 70, 372))
    d.tag(SX + 92, 359, "yes")
    d.arrow((SX + 230, 346), (SX + 230, 372))
    d.tag(SX + 250, 359, "no")
    d.box(SX, 372, 140, 128, "step", "Quiet underline", ["its group's tone", "no number", "in no sequence"])
    d.box(SX + 160, 372, 140, 128, "wait", "Not shown", ["no control on", "the card; reply", "in the field"])
    d.arrow((SX + 70, 500), (SX + 70, 520))
    d.box(SX, 520, SW, 90, "step", "A tap: Problem… · You do it", [
        "You do it: only when the agent could",
        "~(`only_user` false)",
    ])
    # The field.
    d.arrow((AX + AW / 2, 688), (AX + AW / 2, 712))
    d.arrow((SX + SW / 2, 610), (SX + SW / 2, 712))
    d.box(32, 712, 896, 148, "card", "A choice writes one line into the reply field; nothing goes until you send", [
        "`1. Give the account name for the rules: user`",
        "`2. “Should the new rules replace the old ones?”: yes`",
        "`Restart the mail daemon on the Mac: problem: it asks for a password`",
        "~an ask's line has its mark's number (2+ asks); a step's has none; no line's start begins another's",
        "~the field is the only copy: the card reads the lines back; after an ask the pop-out goes to the next open ask",
    ], gap=18)
    d.box(374, 372, 212, 128, "in", "Read from the reply", [
        "word for word, outside", "code, in one block (one", "cell of a table); no", "overlap with an earlier", "mark",
    ], gap=16)
    d.arrow((374, 386), (348, 386), (348, 329), (332, 329), dim=True)
    d.arrow((586, 386), (612, 386), (612, 329), (628, 329), dim=True)
    return d


def quick() -> Diagram:
    d = Diagram("quick", 960, 890, "The quick-reply bar (0.186.0)",
                "Buttons by the turn's state, in your list's order; the asks decide the answer buttons.",
                "A working card shows the working actions. An idle card read by signals or the phrase rules shows its state's "
                "actions. A classified card counts its asks: none gives keep going; one ask gets buttons by its answer; "
                "two or more get the ask button. Continue, simplify, recap and hand off show by state on any card.")
    d.box(32, 92, 896, 50, "in", "A card in the needs-you or idle lane", [])
    d.arrow((480, 142), (480, 162))
    d.question(330, 162, 300, 34, "Is the agent working?")
    d.arrow((630, 179), (690, 179))
    d.tag(660, 179, "yes")
    d.box(690, 150, 238, 92, "in", "Working actions", [
        "recap · status · wrap up",
        "then test (after the turn)",
        "~text steers; no ⌃ keys",
    ])
    d.arrow((480, 196), (480, 250))
    d.tag(480, 223, "no")
    d.question(330, 250, 300, 34, "How was the turn read?")
    # Signals or the phrase rules.
    d.arrow((330, 267), (147, 267), (147, 300))
    d.tag(238, 267, "signal or rules")
    d.box(32, 300, 230, 220, "rule", "Signals or rules", [
        "asks → yes · no",
        "offers → keep going",
        "failed → retry ·",
        "   work through it",
        "blocked → work through it",
        "~the rules' one question",
        "~may be the wrong one, so",
        "~such a card has no marks",
    ])
    # The classifier.
    d.arrow((480, 284), (480, 316))
    d.tag(480, 300, "classifier")
    d.question(330, 316, 300, 34, "How many asks?")
    d.arrow((330, 333), (311, 333), (311, 590), (262, 590))
    d.tag(311, 460, "0")
    d.box(32, 540, 230, 110, "card", "keep going", [
        "the turn asks nothing",
        "(steps or waits only)",
        "~no yes, no",
    ])
    d.arrow((480, 350), (480, 380))
    d.tag(480, 365, "1")
    d.box(330, 380, 300, 410, "ask", "One ask: by its answer", [
        "!yes or no (or no word):",
        "   yes · no",
        "!a pick with options:",
        "   each option sends its words,",
        "   ★ on the one it recommends;",
        "   you decide · advise me when it",
        "   recommends none",
        "!a pick with no options:",
        "   you decide · advise me",
        "!which of these:",
        "   Pick some… opens its toggles",
        "!an open question:",
        "   no button; the field's placeholder",
        "   says what it asks",
        "!a sign-in:",
        "   done sends “Done, I signed in.”",
        "~steps beside it change nothing",
    ], gap=19)
    d.arrow((630, 333), (794, 333), (794, 380))
    d.tag(712, 333, "2 or more")
    d.box(660, 380, 268, 140, "card", "The ask button", [
        "its face: the asks not answered;",
        "it opens the tray; marks numbered",
        "~no yes, no: they would not say",
        "~which ask they answer",
    ])
    d.box(660, 540, 268, 250, "in", "Any idle card, by state", [
        "continue: any turn (sends `.`)",
        "simplify: a reply of 560 or more",
        "   characters, or it asks (`/btw`)",
        "recap: any turn (`/btw`)",
        "hand off: context at 60 % or more",
        "",
        "!⌃1–⌃4 send the first four of",
        "!these buttons",
        "~not the options or done",
        "~your list, your labels: settings",
    ])
    d.box(32, 810, 896, 50, "in", "The buttons show in your list's order (settings, Replies); each sends its text as written", [])
    return d


DIAGRAMS = (overview, classifier, queue, marks, quick)


def write_css() -> str:
    return f"""/* Theme-aware diagrams (docs/decides/, written by tools/diagrams.py; do not
   edit by hand). More weight than each SVG's own `.simul-diagram` rules, so
   the site's palette toggle (data-md-color-scheme on <html>) wins when a page
   inlines the SVG with `--8<--`. On its own an SVG keeps its light tokens and
   its `@media (prefers-color-scheme: dark)` block. */

.simul-diagram {{
  display: block;
  max-width: 100%;
  height: auto;
  margin: 1.2rem auto;
}}

[data-md-color-scheme="default"] .simul-diagram {{
{tokens_css("light", "  ")}
}}

[data-md-color-scheme="slate"] .simul-diagram {{
{tokens_css("dark", "  ")}
}}
"""


def main() -> int:
    os.makedirs(OUT_SVG, exist_ok=True)
    os.makedirs(os.path.dirname(OUT_CSS), exist_ok=True)
    warnings: list[str] = []
    for make in DIAGRAMS:
        d = make()
        with open(os.path.join(OUT_SVG, d.name + ".svg"), "w", encoding="utf-8") as f:
            f.write(d.svg())
        warnings += d.warnings
    with open(OUT_CSS, "w", encoding="utf-8") as f:
        f.write(write_css())
    for w in warnings:
        print("fit?", w, file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
