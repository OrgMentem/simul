#!/bin/bash
# Keep the documentation site user-facing: no Simul version history, owner
# quotes, source names or test provenance. Those belong in CHANGELOG.md and
# dev/ (see CONTRIBUTING.md, "Documentation").
set -eu
cd "$(dirname "$0")/.."

python3 -B - <<'PY'
from pathlib import Path
import html
import re
import sys

RULES = [
    (re.compile(r"\b0\.\d{2,3}\.\d+\b"), "Simul version (history goes in CHANGELOG.md)"),
    (re.compile(r"[\w/-]+\.luau\b"), "source file name"),
    (re.compile(r"(?<![\w.~/-])(?:tools|dev|tests|prototype|lib)/"), "repository path"),
    (re.compile(r"\bsandbox", re.IGNORECASE), "test provenance"),
    (re.compile(r"\bprob(?:e|es|ed|ing)\b", re.IGNORECASE), "test provenance"),
]
# The changelog page only includes the root CHANGELOG.md.
SKIP = {Path("docs/changelog.md")}


def shown_text(path):
    text = path.read_text(encoding="utf-8")
    if path.suffix == ".svg":
        # Only the drawn words of a diagram: its <text> elements, one per line.
        texts = re.findall(r"<text\b[^>]*>(.*?)</text>", text, flags=re.DOTALL)
        return [html.unescape(re.sub(r"<[^>]+>", "", t)) for t in texts]
    # Comments (such as the keys page's generator marker) are not shown.
    text = re.sub(r"<!--.*?-->", lambda m: "\n" * m.group().count("\n"), text, flags=re.DOTALL)
    return text.splitlines()



CREDIT = re.compile(
    r"\b(?i:user),\s+\d{4}-\d{2}-\d{2}"
    r"|\b(?P<name>[^\W\d_]+(?:['’-][^\W\d_]+)*)\s+\(\s*\d{4}-\d{2}-\d{2}\s*\)"
)
ATX = re.compile(r"#{1,6}(?:\s|$)")
SETEXT = re.compile(r"(?:=+|-+)\s*$")
THEMATIC = re.compile(r"(?:(?:\*\s*){3,}|(?:-\s*){3,}|(?:_\s*){3,})$")
LIST_ITEM = re.compile(r"(?:[-+*]|\d{1,9}[.)])(?: +|$)")
FENCE = re.compile(r"(~{3,}).*$|(`{3,})(?!`)[^`]*$")
QUOTE = re.compile(r"(?: {0,3}> ?)+")


def prose_paragraphs(lines):
    first, paragraph = 0, []
    quote_depth = item_indent = 0
    fence = None
    for number, line in enumerate(lines, 1):
        line = line.expandtabs(4)
        quote = QUOTE.match(line) if fence is None or quote_depth else None
        depth = quote[0].count(">") if quote else 0
        if fence and depth > quote_depth:
            continue  # A quoted example can contain another quote marker.
        if depth != quote_depth:
            if paragraph:
                yield first, "\n".join(paragraph)
                paragraph = []
            quote_depth, item_indent, fence = depth, 0, None
        if quote:
            line = line[quote.end():]
        text = line.lstrip()
        if fence:
            closing = text.rstrip()
            if len(closing) >= len(fence) and not closing.strip(fence[0]):
                fence = None
            continue
        indent = len(line) - len(text)
        if not paragraph and indent < item_indent:
            item_indent = 0
        if not paragraph and indent >= item_indent + 4:
            continue  # Indented code cannot interrupt a paragraph.
        if paragraph and indent >= item_indent and SETEXT.fullmatch(text):
            paragraph = []  # The preceding text is a heading.
            continue
        if not text or THEMATIC.fullmatch(text):
            if paragraph:
                yield first, "\n".join(paragraph)
                paragraph = []
            continue
        item = LIST_ITEM.match(text)
        if item:
            if paragraph:
                yield first, "\n".join(paragraph)
                paragraph = []
            item_indent = indent + item.end()
            text = text[item.end():]
        opening = FENCE.fullmatch(text)
        if opening or ATX.match(text) or text.startswith("|"):
            if paragraph:
                yield first, "\n".join(paragraph)
                paragraph = []
            if opening:
                fence = opening[1] or opening[2]
            elif text.startswith("|"):
                yield number, text
            continue
        if not paragraph:
            first = number
        paragraph.append(text)
    if paragraph:
        yield first, "\n".join(paragraph)


def dated_credits(lines):
    for first, paragraph in prose_paragraphs(lines):
        for match in CREDIT.finditer(paragraph):
            name = match["name"]
            if name is None or name.lower() == "user" or name[0].isupper():
                number = first + paragraph.count("\n", 0, match.start())
                yield number, " ".join(match[0].split())


for left, right in (
    ("(user,", "2026-12-02: example)"),
    ("The user", "(2026-12-02)"),
    ("Alice", "(2026-12-02)"),
):
    for separator in (" ", "\n"):
        text = "Earlier prose.\n" + left + separator + right
        matches = list(dated_credits(text.splitlines()))
        if len(matches) != 1 or matches[0][0] != 2:
            sys.exit(f"FAIL docs credit self-test: expected a match at line 2 in {text!r}, got {matches!r}")
    text = left + "\n\n" + right
    if list(dated_credits(text.splitlines())):
        sys.exit(f"FAIL docs credit self-test: crossed a blank line in {text!r}")

for text in (
    "2026-12-02", "Alice", "Alice\n## Heading\n(2026-12-02)",
    "Alice\n=====\n(2026-12-02)", "- Alice\n- (2026-12-02)",
    "Alice\n~~~text\n(user, 2026-12-02: example)\n~~~\n(2026-12-02)",
    "1. A list item.\n\n   ```text\n   Alice (2026-12-02)\n   ```",
    "    The user (2026-12-02)",
):
    if list(dated_credits(text.splitlines())):
        sys.exit(f"FAIL docs credit self-test: matched {text!r}")

if list(dated_credits(["- Alice", "  (2026-12-02)"])) != [(1, "Alice (2026-12-02)")]:
    sys.exit("FAIL docs credit self-test: missed a wrapped credit in a list item")
failures = 0
pages = sorted(Path("docs").rglob("*.md")) + sorted(Path("docs/assets/diagrams").glob("*.svg"))
for path in pages:
    if path in SKIP:
        continue
    lines = shown_text(path)
    if path.suffix == ".md":
        for number, credit in dated_credits(lines):
            failures += 1
            print(f"FAIL {path}:{number}: owner quote or request: {credit!r}", file=sys.stderr)
    for number, line in enumerate(lines, 1):
        for pattern, reason in RULES:
            match = pattern.search(line)
            if match:
                failures += 1
                print(f"FAIL {path}:{number}: {reason}: {match.group()!r}", file=sys.stderr)

if failures:
    sys.exit(f"{failures} lines break the documentation rules in CONTRIBUTING.md")
print("ok docs pages hold no history, source names or test provenance")
PY
