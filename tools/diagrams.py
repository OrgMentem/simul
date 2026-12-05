#!/usr/bin/env python3
"""Draw the diagrams of the documentation's How it decides and Reply pages.

Writes docs/assets/diagrams/<name>.svg and docs/stylesheets/diagrams.css.
Run from the plugin folder: python3 tools/diagrams.py

Each SVG carries the light tokens and a `prefers-color-scheme: dark` block, so
it reads on its own (GitHub, an image viewer). diagrams.css gives the same
tokens for each site palette (`data-md-color-scheme` on <html>), with more
weight than the SVG's own rules, so the site's light/dark toggle wins when a
page inlines the SVG with pymdownx.snippets (`--8<--`).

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
    d = Diagram("overview", 720, 320, "Read the reason on an agent’s card",
                "The reason tells you what happened: a question, a failed turn or a report.",
                "An open omp question shows dialog. A failed turn shows failed. A blocked to-do shows blocked. "
                "For a finished turn, the reason helps set the queue order, request marks and quick replies.")
    d.text(32, 104, "Examples of card reasons", "strong")
    d.box(32, 118, 204, 76, "sig", "dialog", ["An omp question is open."])
    d.box(248, 118, 208, 76, "sig", "failed", ["The turn failed. Look for", "the red cross."])
    d.box(468, 118, 220, 76, "sig", "blocked", ["The agent marked a to-do", "as blocked and said why."])
    d.text(32, 234, "On a finished turn, the reason helps set:", "strong")
    d.box(32, 248, 204, 42, "queue", "The queue order", center=True)
    d.box(248, 248, 208, 42, "card", "Marks on the reply", center=True)
    d.box(468, 248, 220, 42, "card", "Quick replies", center=True)
    return d


def classifier() -> Diagram:
    d = Diagram("classifier", 680, 436, "What does the finished turn ask of you?",
                "The classifier reads the turn. Look for its reason on the card.",
                "A request gives asks. Without a request, a wait for a build, review or person gives awaits. "
                "Otherwise the reason is done. Without a usable classifier result, the card says by rules and has no request marks.")
    d.question(32, 100, 268, 38, "Does the agent ask anything of you?")
    d.arrow((300, 119), (380, 119))
    d.tag(340, 119, "yes")
    d.box(380, 88, 268, 62, "ask", "asks", ["The header shows the main request."])
    d.arrow((166, 138), (166, 188))
    d.tag(166, 163, "no")
    d.question(32, 188, 268, 38, "Is it waiting for something else?")
    d.arrow((300, 207), (380, 207))
    d.tag(340, 207, "yes")
    d.box(380, 176, 268, 72, "wait", "awaits", ["The agent waits for a build,", "review or person."])
    d.arrow((166, 226), (166, 268))
    d.tag(166, 247, "no")
    d.box(32, 268, 268, 40, "in", "done", center=True)
    d.box(32, 332, 616, 82, "rule", "When the card says “by rules”", [
        "The classifier is off, unavailable or gave no usable result. You see no request marks.",
        "The words set the reason. For example, “if you want” can give offers.",
    ])
    return d


def queue() -> Diagram:
    d = Diagram("queue", 760, 474, "Which agent comes first?",
                "The hotkey, bar item and widget follow the same order as the Agents view.",
                "Needs you includes agents that need input and finished turns. Working includes agents waiting for a working partner. "
                "Idle includes dismissed and snoozed agents. Within Needs you, compare cache state first, then deadline or reason, "
                "then time waiting and pane number.")
    d.box(32, 92, 232, 100, "queue", "Needs you", [
        "The agent needs input, Tern",
        "no longer draws its pane,",
        "or the turn finished.",
    ])
    d.box(276, 92, 212, 100, "step", "Working", [
        "The agent works or waits",
        "for a working partner.",
        "~Longest working first.",
    ])
    d.box(500, 92, 228, 100, "wait", "Idle", [
        "Other agents, including those",
        "you dismissed or snoozed.",
    ])
    d.arrow((148, 192), (148, 220))
    d.box(32, 220, 696, 60, "queue", "Compare cache states first", [
        "Expiring comes first, then warm, then unknown, then cold.",
    ])
    d.arrow((200, 280), (200, 306))
    d.arrow((552, 280), (552, 306))
    d.box(32, 306, 336, 62, "queue", "Both expiring or both warm", ["The earliest cache deadline comes first."])
    d.box(392, 306, 336, 62, "queue", "Both unknown or both cold", ["Use the reason: a question precedes a report."])
    d.arrow((200, 368), (200, 394))
    d.arrow((552, 368), (552, 394))
    d.box(32, 394, 696, 60, "in", "If the agents still tie", [
        "The longest wait comes first. If the wait is the same, use the lower pane number.",
    ])
    return d


def marks() -> Diagram:
    d = Diagram("marks", 704, 396, "Where to reply to a request",
                "Turn on “Mark what a reply asks” for finished turns. Phrase rules give no marks.",
                "An ask highlights matching words and otherwise appears in the ask tray. A step underlines matching words; "
                "otherwise type in the reply field. A wait has no mark. Choosing a response on a mark writes a draft line without sending it.")
    d.text(32, 106, "Request", "strong")
    d.text(196, 106, "Its words match the reply", "strong")
    d.text(468, 106, "No matching words", "strong")
    for y, tone, name, match, missing in [
        (120, "ask", "Ask", "Highlight (number for 2+)", "Open the ask tray."),
        (185, "step", "Step", "Underline without a number", "Use the reply field."),
        (250, "wait", "Wait", "No mark", "No control."),
    ]:
        d.box(32, y, 132, 48, tone, name)
        d.box(196, y, 244, 48, tone, match)
        d.box(468, y, 204, 48, tone, missing)
    d.box(32, 322, 640, 56, "card", "Select a mark to reply", [
        "A choice writes a line in your draft. Review the draft before you send it.",
    ])
    return d


def quick() -> Diagram:
    d = Diagram("quick", 736, 524, "Which quick replies appear?",
                "On a classified turn, count only the asks. Steps and waits do not count.",
                "With only steps or waits, use keep going or ship. A report gets the buttons review, show, ship and next? in that order. "
                "With several asks, use the ask tray or decide. A single ask gets replies that fit the request. "
                "A single choice sends immediately. For several choices, the round ask button opens the toggles; review them before sending. "
                "An open question or several choices also get decide. "
                "Phrase rules, failures and working agents have their own quick replies.")
    d.box(32, 92, 212, 62, "card", "No asks", ["keep going, ship, review…"])
    d.box(32, 166, 212, 62, "ask", "One ask", ["Find the request at right."])
    d.box(32, 240, 212, 62, "card", "Two or more asks", ["Ask tray, or decide."])
    d.arrow((244, 197), (284, 197))
    d.box(284, 92, 420, 242, "ask", "Replies for one ask", [
        "!Yes or no: choose yes or no.",
        "",
        "!Pick one: choose an item to send its words now.",
        "No recommendation? Try decide or advise.",
        "!Pick several: the round ask button opens the toggles.",
        "Review your draft before sending, or use decide.",
        "",
        "!Open question: type in the field, or use decide.",
        "!Sign-in: done sends “Done, I signed in.”",
    ], gap=20)
    d.text(32, 366, "Other quick replies", "strong")
    d.box(32, 380, 388, 120, "rule", "Phrase rules or a signal", [
        "Question: yes or no. Offer: keep going or ship.",
        "Failed turn: retry or unblock.",
        "Blocked to-do: unblock.",
        "Report: review, show, ship, next?",
    ])
    d.box(436, 380, 268, 120, "card", "Working agent", [
        "status: ask about work.",
        "wrap up: finish the current step.",
        "test: test after the turn.",
    ])
    return d


def cold() -> Diagram:
    d = Diagram("cold", 800, 660, "Which context should the reply carry?",
                "Simul’s recommendation for a reply to an idle agent with a summary.",
                "While the full context is still cached: keep the summary if the full context fills 70% of the window; "
                "use the cached full context if the last task was shorter than the summary's break-even; else keep the summary. "
                "After the cache expires, for contexts under 450K tokens: snapcompact if the judge gives 0.40 or more that the "
                "message needs lost detail, or if the summary keeps under 30% of recent names and paths for a message of 40 or more "
                "characters with no status or go-ahead cue; else keep the summary.")
    d.text(32, 104, "While the full context is still cached", "strong")
    d.question(32, 118, 420, 38, "Would the full context fill 70% or more of the window?")
    d.arrow((452, 137), (500, 137))
    d.tag(476, 137, "yes")
    d.box(500, 106, 268, 62, "card", "Keep the summary", ["It leaves room for the work."])
    d.arrow((242, 156), (242, 206))
    d.tag(242, 181, "no")
    d.question(32, 206, 420, 38, "Is the last task shorter than the summary’s break-even?")
    d.arrow((452, 225), (500, 225))
    d.tag(476, 225, "yes")
    d.box(500, 194, 268, 62, "step", "Full context (cached)", ["Cheaper for a short follow-up."])
    d.arrow((242, 244), (242, 290))
    d.tag(242, 267, "no")
    d.box(32, 290, 420, 62, "card", "Keep the summary", ["Cheaper per call; it pays back its first send."])
    d.text(32, 404, "After the cache expires (contexts under 450K tokens)", "strong")
    d.question(32, 418, 420, 38, "Judge: 0.40 or more that the message needs lost detail?")
    d.arrow((452, 437), (500, 437))
    d.tag(476, 437, "yes")
    d.box(500, 406, 268, 62, "ask", "Snapcompact", ["Restores and shrinks the context."])
    d.arrow((242, 456), (242, 506))
    d.tag(242, 481, "no")
    d.question(32, 506, 420, 38, "Does the summary keep under 30% of recent names?")
    d.arrow((452, 525), (500, 525))
    d.tag(476, 525, "yes")
    d.box(500, 494, 268, 78, "ask", "Snapcompact", ["For a message of 40+ characters", "with no status or go-ahead cue."])
    d.arrow((242, 544), (242, 594))
    d.tag(242, 569, "no")
    d.box(32, 594, 420, 42, "card", "Keep the summary", center=True)
    return d


DIAGRAMS = (overview, classifier, queue, marks, quick, cold)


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
