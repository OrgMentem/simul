#!/usr/bin/env python3
"""Text format and comparison for layout-diff.sh; no Tern or Git side effects."""

import difflib
import json
import re
import sys
from collections import defaultdict
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path


DIGITS = re.compile(r"[0-9]")
SPINNER_GLYPHS = set("·✢✳✶✻✽⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏")


def rounded(value):
    # Match jq's rounding, but keep a fixed decimal place for readable diffs.
    result = Decimal(str(value)).quantize(Decimal("0.1"), rounding=ROUND_HALF_UP)
    return "0.0" if result == 0 else str(result)


def dump():
    tree = json.load(sys.stdin)
    if not tree.get("ok") or tree.get("truncated") or not tree.get("nodes"):
        raise ValueError("Tern returned an empty, failed, or truncated tree")
    nodes = tree["nodes"]
    if not any("ar-app" in (node.get("class") or "").split() for node in nodes):
        raise ValueError("the roster is missing from the tree")
    for node in nodes:
        rect = node.get("rect")
        if not isinstance(rect, list) or len(rect) != 4:
            raise ValueError("a tree node has no four-number rect")
        name = node.get("class") or node["tag"]
        text = DIGITS.sub("#", node.get("text") or "")[:60]
        print(f"{name}\t[{','.join(rounded(n) for n in rect)}]\t"
              f"{json.dumps(text, ensure_ascii=False)}")


def ignored(name, text):
    classes = name.split()
    return (any(c in {"strip", "sf-spin", "sf-mt-fill", "sf-caret"}
                or c.startswith("ar-ld-") for c in classes)
            or (name == "span" and text in SPINNER_GLYPHS))


def load(path):
    nodes = []
    arrival_icon = False
    for number, line in enumerate(path.read_text().splitlines(), 1):
        try:
            name, rect, text = line.split("\t")
            rect, text = json.loads(rect), json.loads(text)
            if len(rect) != 4 or not isinstance(text, str):
                raise ValueError("invalid rect or text")
        except (ValueError, TypeError) as error:
            raise ValueError(f"{path}:{number}: invalid layout line: {error}") from error
        # Arrival decorations animate their otherwise plain icon children.
        # A card with an arrival marker is not a decoration: keep its children.
        classes = name.split()
        icon = name in {"sf sf-icon", "ico"}
        if not icon:
            arrival_icon = ("ar-card" not in classes
                            and any(c.startswith("ar-ld-") for c in classes))
        if not ignored(name, text) and not (arrival_icon and icon):
            # Tern alternates these classes to replay its scrollbar fade.
            if "sf-scroll-bar" in classes:
                classes = [c for c in classes if c not in {"fa", "fb"}]
            canonical = " ".join(sorted(classes))
            line = canonical + "\t" + line.split("\t", 1)[1]
            nodes.append((line, canonical, rect, text))
    if not nodes:
        raise ValueError(f"{path}: no layout nodes")
    return nodes


def size_changes(before, after):
    # Match by class and text first. This keeps inserted nodes from shifting
    # every following node's size report. Repeated nodes retain document order.
    groups = []
    for nodes in (before, after):
        by_identity = defaultdict(list)
        for _, name, rect, text in nodes:
            by_identity[name, text].append(tuple(rect[2:]))
        groups.append(by_identity)
    for identity in sorted(groups[0].keys() | groups[1].keys()):
        old, new = (group.get(identity, []) for group in groups)
        matcher = difflib.SequenceMatcher(a=old, b=new, autojunk=False)
        for operation, i, j, k, end in matcher.get_opcodes():
            if operation == "equal":
                continue
            for offset in range(max(j - i, end - k)):
                left = old[i + offset] if i + offset < j else None
                right = new[k + offset] if k + offset < end else None
                yield identity[0], left, right


def dimensions(size):
    return "(absent)" if size is None else " × ".join(rounded(n) for n in size)


def compare(left, right):
    directories = (Path(left), Path(right))
    for directory in directories:
        if not directory.is_dir():
            raise ValueError(f"not a record directory: {directory}")
    files = [{file.stem: file for file in directory.glob("*.txt")}
             for directory in directories]
    names = sorted(files[0].keys() | files[1].keys())
    if not names:
        raise ValueError("the directories contain no layout records")
    different = 0
    for name in names:
        records = [load(group[name]) if name in group else [] for group in files]
        matcher = difflib.SequenceMatcher(a=[node[0] for node in records[0]],
                                         b=[node[0] for node in records[1]], autojunk=False)
        changed = sum(max(j - i, end - k)
                      for operation, i, j, k, end in matcher.get_opcodes()
                      if operation != "equal")
        missing = " (screen missing from A)" if name not in files[0] else (
            " (screen missing from B)" if name not in files[1] else "")
        print(f"{name}: {changed} changed lines{missing}")
        if changed:
            different += 1
            sizes = list(size_changes(*records))
            if not sizes:
                print("  No node size changes (only positions, classes, or text).")
            for node_class, old, new in sizes:
                print(f"  {node_class}: {dimensions(old)} -> {dimensions(new)}")
    print(f"{different}/{len(names)} screens differ (animation-only nodes ignored).")
    return int(different != 0)


def main():
    try:
        if sys.argv[1:] == ["dump"]:
            dump()
            return 0
        if len(sys.argv) == 4 and sys.argv[1] == "compare":
            return compare(*sys.argv[2:])
        raise ValueError("usage: layout-diff.py dump | compare A B")
    except (ValueError, OSError, KeyError) as error:
        print(f"layout-diff: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
