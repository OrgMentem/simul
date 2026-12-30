"""Pane-width copies of the 1100 px and 900 px `@media (max-width)` blocks.

Tern's `@media` sees the window, not the pane, so a roster beside a shell in
a wide window got the wide layout in half the width. The roster puts its
pane's width classes on the root of each region (`pw-1100`, `pw-900`;
lib/contracts.luau `Contracts.pane_class`, from `cx.cols`), and each
`@media (max-width: 1100px)` or `(max-width: 900px)` block is followed by a
copy of its rules under `:where(.pw-N)`, so they apply when the window OR the
pane is that narrow. `:where()` adds no specificity, and the copy sits right
after its block, so each copied rule weighs what the block's rule does.

Only those two widths, and the `@media` blocks stay (0.101.2): the classes
come from the host, which learns the pane's size late when the iPhone takes
the pane (0.101.0 converted every width block, and a phone showed the wide
layout for about 10 s at each open). The phone's layouts (640 px, 520 px,
500 px high) stay `@media` alone: a phone's window decides them at once.

Where the condition goes in a selector (the roots carry the classes):
- a compound with a root class (`.ar-app`, …) takes it: `.ar-app:where(.pw-900)`;
- after a leading region (`.sf-region[data-surface=…]`, `.sf-region.sf-region`)
  it is the next ancestor: `.sf-region[…] :where(.pw-900) .ar-lane`;
- anything else gets it as an ancestor: `:where(.pw-900) .ar-lane`.
A run of rules that all start with that ancestor is nested in it.
A rule none of these fit (Tern's own nodes outside the roots, a child
combinator after the region, a nested `&` outside a region rule) has no copy.

    python3 tools/pane_css.py FILE...           write the copies
    python3 tools/pane_css.py --check FILE...   exit 1 when a copy is stale
`tools/carousel-css.py` passes its output through `sync()`.
"""

import re
import sys

ROOTS = ("ar-app", "ar-dock", "ar-sheet-layer")
WIDTH = re.compile(r"^\(\s*max-width:\s*(\d+)px\s*\)$")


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


REGION = re.compile(r"^\.sf-(region|layer|main|dock)\[data-surface=[^\]]*\]$|^\.sf-region\.sf-region$")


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


def _nest(css, cond):
    """The copy with each run of two or more rules under `cond ` written once,
    the prefix over the run: the same selectors in the same order, fewer bytes."""
    out, run, i, start = [], [], 0, 0

    def flush():
        if len(run) > 1:
            body = "\n".join(", ".join("&" + s[len(cond):] for s in sels) + " " + block for sels, block in run)
            out.append(f"{cond} {{\n{body}\n}}")
        else:
            out.extend(", ".join(sels) + " " + block for sels, block in run)
        run.clear()

    while i < len(css):
        k = _skip(css, i)
        if k != i:
            i = k
            continue
        if css[i] == "{":
            sels = [s.strip() for s in _split_top(css[start:i], ",")]
            end = _close(css, i)
            block = css[i : end + 1]
            if all(s.startswith(cond + " ") for s in sels):
                run.append((sels, block))
            else:
                flush()
                out.append(", ".join(sels) + " " + block)
            i = start = end + 1
            continue
        i += 1
    flush()
    return "\n".join(out)


def _dedent(text):
    return re.sub(r"(?m)^\t", "", text)


COPY = re.compile(r"\n?/\* pane copy \(tools/pane_css\.py\) \*/\n.*?/\* end pane copy \*/\n?", re.S)
COPIED = ("1100", "900")


def sync(css):
    """css with a fresh copy after each 1100 and 900 px width block (the old
    copies dropped); returns (text, rules with no copy)."""
    css = COPY.sub("\n", css)
    out, i, missing = [], 0, []
    for m in re.finditer(r"@media\s*([^{;]*)\{", css):
        if m.start() < i:
            continue
        q = re.sub(r"\s+", " ", m.group(1).strip())
        w = WIDTH.match(q)
        if not w or w.group(1) not in COPIED:
            continue
        if _depth(css, m.start()) != 0:
            missing.append(f"@media {q}: inside a rule")
            continue
        end = _close(css, m.end() - 1)
        kept = []
        cond = f":where(.pw-{w.group(1)})"
        moved = rules(css[m.end() : end], cond, kept)
        if moved is None:
            missing.append(f"@media {q}: a nested at-rule")
            continue
        # Comments stay with the block; the copy is rules only.
        body = re.sub(r"/\*.*?\*/", "", _dedent(moved), flags=re.S)
        body = _nest("\n".join(line for line in body.split("\n") if line.strip()), cond)
        out.append(css[i : end + 1])
        out.append("\n/* pane copy (tools/pane_css.py) */\n" + body + "\n/* end pane copy */\n\n")
        missing += [f"@media {q}: {k.strip()[:100]}" for k in kept]
        i = end + 1
        while i < len(css) and css[i] == "\n":
            i += 1
    out.append(css[i:])
    return "".join(out), missing


if __name__ == "__main__":
    check = "--check" in sys.argv
    stale = 0
    for f in [a for a in sys.argv[1:] if not a.startswith("--")]:
        src = open(f).read()
        text, missing = sync(src)
        for k in missing:
            print(f"{f}: no copy for {k}")
        if text != src:
            if check:
                print(f"{f}: its pane copies are stale: run python3 tools/pane_css.py {f}")
                stale += 1
            else:
                open(f, "w").write(text)
    sys.exit(1 if stale else 0)
