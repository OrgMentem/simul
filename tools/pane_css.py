"""Pane-size CSS: rules that were `@media (max-width: N)` read the pane instead.

Tern's `@media` sees the window, not the pane, so a block beside a shell in a
wide window got the wide layout in half the width. The roster puts the pane's
size classes on the root of each region (`pw-<N>`, lib/contracts.luau
`Contracts.pane_class`); `convert(css)` rewrites every `@media (max-width: N)`
block of a stylesheet into the same rules under `:where(.pw-N)`, which adds no
specificity, so each rule weighs what it did and keeps its place in the
cascade. A block that also asks for a height keeps `@media (max-height: …)`
around the converted rules (heights stay the window's: the phone's keyboard).

Where the condition goes in a selector (the roots carry the classes):
- a compound with a root class (`.ar-app`, …) takes it: `.ar-app:where(.pw-640)`;
- after a leading region (`.sf-region[data-surface=…]`) it is the next
  ancestor: `.sf-region[…] :where(.pw-640) .ar-lane`;
- anything else gets it as an ancestor: `:where(.pw-640) .ar-lane`.
A rule with a selector none of these fit (Tern's own nodes outside the roots,
a child combinator after the region, a nested `&`) stays in its `@media`.

`tools/carousel-css.py` writes its width blocks through `rules()`; the hand-
written stylesheets were converted once with `python3 tools/pane_css.py FILE…`
(2026-11-12).
"""

import re
import sys

ROOTS = ("ar-app", "ar-dock", "ar-scrim", "ar-sheet-layer")
WIDTH = re.compile(r"^\(\s*max-width:\s*(\d+)px\s*\)$")
JOINT = re.compile(r"^\(\s*max-width:\s*(\d+)px\s*\)\s+and\s+(\(\s*max-height:\s*\d+px\s*\))$")


def _skip(s, i):
    """Index past a comment or string starting at i, else i."""
    if s.startswith("/*", i):
        return s.index("*/", i + 2) + 2
    if s[i] in "'\"":
        q, j = s[i], i + 1
        while s[j] != q:
            j += 2 if s[j] == "\\" else 1
        return j + 1
    return i


def _close(s, i):
    """Index of the `}` that closes the block whose `{` is at i."""
    depth, j = 0, i
    while True:
        k = _skip(s, j)
        if k != j:
            j = k
            continue
        c = s[j]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return j
        j += 1


def _split_top(text, sep):
    parts, depth, cur = [], 0, ""
    for c in text:
        if c in "([":
            depth += 1
        elif c in ")]":
            depth -= 1
        if c == sep and depth == 0:
            parts.append(cur)
            cur = ""
        else:
            cur += c
    parts.append(cur)
    return parts


def _compounds(sel):
    """[(combinator, compound)] at the top level of one selector."""
    out, depth, cur, comb, i = [], 0, "", "", 0
    while i < len(sel):
        c = sel[i]
        if c in "([":
            depth += 1
        elif c in ")]":
            depth -= 1
        if depth == 0 and c in " >+~\t\n":
            if cur:
                out.append((comb, cur))
                cur, comb = "", ""
            if c in ">+~":
                comb = c
            elif not comb:
                comb = " "
            i += 1
            continue
        cur += c
        i += 1
    if cur:
        out.append((comb, cur))
    return out


def _join(parts):
    s = ""
    for comb, comp in parts:
        if not s:
            s = comp
        elif comb == " ":
            s += " " + comp
        else:
            s += f" {comb} {comp}"
    return s


def selector(sel, cond):
    """`sel` under `cond`, or None when it cannot be placed."""
    sel = sel.strip()
    if "/*" in sel or "&" in sel or not sel:
        return None
    parts = _compounds(sel)
    # Tern's own regions and views (`.tv-*`, a region further in): outside the roots.
    tern = re.compile(r"\.sf-(region|main|dock|layer)\b|data-surface|^\.tv-")
    if any(tern.search(comp) for _, comp in parts[1:]) or parts[0][1].startswith(".tv-"):
        return None
    root = re.compile(r"\.(%s)(?![\w-])" % "|".join(ROOTS))
    for n, (comb, comp) in enumerate(parts):
        if root.search(comp):
            parts[n] = (comb, comp + cond)
            return _join(parts)
    first = parts[0][1]
    if first.startswith(".sf-region") or first.startswith("[data-surface"):
        if len(parts) < 2 or parts[1][0] != " " or parts[1][1].startswith(".sf-") or parts[1][1].startswith("#"):
            return None
        return _join(parts[:1] + [(" ", cond)] + parts[1:])
    if first.startswith(".sf-") or first.startswith("#") or first.startswith(":root") or first.startswith("html"):
        return None
    return _join([("", cond)] + [(" " if n == 0 else c, p) for n, (c, p) in enumerate(parts)])


def rules(body, cond, kept, place=None):
    """The rules of a block body with their selectors under cond; a rule that
    cannot move goes to `kept` (its text, unchanged) and out of the result."""
    out, i, n = [], 0, len(body)
    start = 0
    while i < n:
        k = _skip(body, i)
        if k != i:
            i = k
            continue
        if body[i] == "{":
            # prelude: from the end of the last rule (comments and spaces kept)
            pre = body[start:i]
            m = re.match(r"(\s*(?:/\*.*?\*/\s*)*)(.*)$", pre, re.S)
            lead, prelude = m.group(1), m.group(2)
            end = _close(body, i)
            block = body[i : end + 1]
            if prelude.lstrip().startswith("@"):
                return None  # a nested at-rule: the caller keeps the block
            if REGION.match(prelude.strip()):
                # A region rule whose children are nested (`& .x`): the
                # condition goes into each child, the region stays.
                inner = rules_nested(block[1:-1], cond, kept)
                if inner is not None:
                    out.append(lead + prelude + "{" + inner + "}")
                    i = end + 1
                    start = i
                    continue
            sels = [(place or selector)(s, cond) for s in _split_top(prelude, ",")]
            if any(s is None for s in sels):
                kept.append(prelude.strip() + " " + block)
                out.append(lead.rstrip(" \t"))
            else:
                trail = re.search(r"\s*$", prelude).group(0)
                out.append(lead + ", ".join(sels) + trail + block)
            i = end + 1
            start = i
            continue
        i += 1
    out.append(body[start:])
    return "".join(out)


REGION = re.compile(r"^\.sf-(region|layer|main|dock)\[data-surface=[^\]]*\]$")


def rules_nested(body, cond, kept):
    """rules() for the children of a region rule: each `& X` is placed as the
    region's descendant; a child that cannot be is kept with its region."""
    def nested(sel, c):
        sel = sel.strip()
        if not sel.startswith("& "):
            return None
        placed = selector(".sf-region " + sel[2:], c)
        return None if placed is None else "&" + placed[len(".sf-region"):]
    mine = []
    res = rules(body, cond, mine, nested)
    if mine:
        return None  # keep the whole region rule in its @media
    return res


def _depth(s, end):
    depth, j = 0, 0
    while j < end:
        k = _skip(s, j)
        if k != j:
            j = k
            continue
        depth += (s[j] == "{") - (s[j] == "}")
        j += 1
    return depth


def _dedent(text):
    return re.sub(r"(?m)^\t", "", text)


def convert(css):
    out, i = [], 0
    stats = {"moved": 0, "kept": []}
    for m in re.finditer(r"@media\s*([^{;]*)\{", css):
        if m.start() < i:
            continue
        q = re.sub(r"\s+", " ", m.group(1).strip())
        if _depth(css, m.start()) != 0:
            if WIDTH.match(q) or JOINT.match(q):
                stats["kept"].append(f"@media {q}: inside a rule")
            continue
        w, j = WIDTH.match(q), JOINT.match(q)
        if not (w or j):
            continue
        end = _close(css, m.end() - 1)
        body = css[m.end() : end]
        px = (w or j).group(1)
        kept = []
        moved = rules(body, f":where(.pw-{px})", kept)
        if moved is None:
            stats["kept"].append(f"@media {q}: a nested at-rule")
            continue
        out.append(css[i : m.start()])
        if w:
            out.append(_dedent(moved).strip("\n"))
            if kept:
                out.append(f"\n@media {q} {{\n\t" + "\n\t".join(kept) + "\n}")
        else:
            out.append(f"@media {j.group(2)} {{" + moved + "}")
            if kept:
                out.append(f"\n@media {q} {{\n\t" + "\n\t".join(kept) + "\n}")
        stats["moved"] += 1
        stats["kept"] += [f"@media {q}: {k[:120]}" for k in kept]
        i = end + 1
    out.append(css[i:])
    return "".join(out), stats


if __name__ == "__main__":
    report = "--report" in sys.argv
    for f in [a for a in sys.argv[1:] if not a.startswith("--")]:
        src = open(f).read()
        text, st = convert(src)
        print(f"{f}: {st['moved']} blocks, {len(text) - len(src):+d} bytes")
        for k in st["kept"]:
            print("  kept", k)
        if not report:
            open(f, "w").write(text)
