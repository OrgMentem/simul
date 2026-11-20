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
    (re.compile(r"\buser,\s+\d{4}-\d{2}-\d{2}|\buser\s+\(\d{4}-\d{2}-\d{2}\)", re.IGNORECASE), "owner quote or request"),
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


failures = 0
pages = sorted(Path("docs").rglob("*.md")) + sorted(Path("docs/assets/diagrams").glob("*.svg"))
for path in pages:
    if path in SKIP:
        continue
    for number, line in enumerate(shown_text(path), 1):
        for pattern, reason in RULES:
            match = pattern.search(line)
            if match:
                failures += 1
                print(f"FAIL {path}:{number}: {reason}: {match.group()!r}", file=sys.stderr)

if failures:
    sys.exit(f"{failures} lines break the documentation rules in CONTRIBUTING.md")
print("ok docs pages hold no history, source names or test provenance")
PY
