"""Short-window copies of marked 640 px and 520 px `@media (max-width)` blocks.

Tern ignores comma-separated media queries, so the upright phone and the
short window need separate blocks. A width block opts in with this comment
as the first thing inside it:

    @media (max-width: 640px) {
        /* + short: tools/short_css.py */
        ...
    }

The same rules follow it in `@media (max-height: 500px)`, without the marker.
Only shared rules belong in a marked block; width-only and height-only rules
stay outside it. The copy sits right after its source, so check the cascade
before moving a hand-written short rule there. The 1100 px and 900 px pane
blocks belong to tools/pane_css.py and cannot opt in here. Both tools use
its comment/string-aware brace parser.

    python3 -B tools/short_css.py FILE...           write the copies
    python3 -B tools/short_css.py --check FILE...   exit 1 when a copy is stale
"""

import re
import sys

from pane_css import COPIED, WIDTH, _close, _depth, _skip

MARKER = re.compile(r"\s*/\*\s*\+ short:\s*tools/short_css\.py\s*\*/")
MEDIA = re.compile(r"@media\s*([^{;]*)\{")
COPY = re.compile(r"\n?/\* short copy \(tools/short_css\.py\) \*/\n.*?/\* end short copy \*/\n?", re.S)


def sync(css):
    """css with a fresh short copy after each marked narrow block (the old
    copies dropped); returns (text, blocks with no copy)."""
    css = COPY.sub("\n", css)
    out, i, j, missing = [], 0, 0, []
    while j < len(css):
        k = _skip(css, j)
        if k != j:
            j = k
            continue
        m = MEDIA.match(css, j)
        if not m:
            j += 1
            continue
        end = _close(css, m.end() - 1)
        body = css[m.end() : end]
        marker = MARKER.match(body)
        if not marker:
            j = m.end()
            continue
        q = re.sub(r"\s+", " ", m.group(1).strip())
        w = WIDTH.match(q)
        problem = None
        if w and w.group(1) in COPIED:
            problem = "also needs a pane copy; only 640 and 520 px blocks can opt in"
        elif not w or w.group(1) not in ("640", "520"):
            problem = "not a 640 or 520 px width block"
        elif _depth(css, m.start()) != 0:
            problem = "inside a rule"
        if problem:
            missing.append(f"@media {q}: {problem}")
            j = end + 1
            continue
        body = "\n" + body[marker.end() :].lstrip("\r\n")
        if not body.endswith("\n"):
            body += "\n"
        out.append(css[i : end + 1])
        out.append("\n/* short copy (tools/short_css.py) */\n@media (max-height: 500px) {" + body + "}\n/* end short copy */\n\n")
        i = end + 1
        while i < len(css) and css[i] == "\n":
            i += 1
        j = i
    out.append(css[i:])
    return "".join(out), missing


if __name__ == "__main__":
    check = "--check" in sys.argv
    stale = 0
    for f in [a for a in sys.argv[1:] if not a.startswith("--")]:
        src = open(f).read()
        text, missing = sync(src)
        for k in missing:
            print(f"{f}: no short copy for {k}")
        stale += bool(missing)
        if text != src:
            if check:
                print(f"{f}: its short copies are stale: run python3 -B tools/short_css.py {f}")
                stale += 1
            else:
                open(f, "w").write(text)
    sys.exit(1 if stale else 0)
