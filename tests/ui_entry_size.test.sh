#!/bin/bash
# Report how far the views are from Tern's limit for a client-side UI bundle:
# "An entry, its modules and its messages together stay within 256 KiB"
# (`tern docs reference/manifest`, `[ui.<name>]`), and a block mounts one
# entry in its pane. dev/ui-bundles-plan.md plans the move to UI bundles.
# Tern counts raw bytes, comments included (Spike 0 row 10, 2026-12-16), and
# an entry from 262,142 bytes up links but breaks the host's plugin catalog.
# This prints both sizes and warns when a group's raw size passes 90 % of
# the limit. It never fails: it is there to show growth, not to block a
# change.
set -u
cd "$(dirname "$0")/.."

python3 - <<'PY'
from glob import glob
import re

LIMIT = 262144
GROUPS = [
    ("roster views (lib/v_*.luau)", sorted(glob("lib/v_*.luau"))),
    ("Kit views (spheres/lib/kit_view, kit_write_view, kit_source_view, kit_git)",
     [f"spheres/lib/{m}.luau" for m in ("kit_view", "kit_write_view", "kit_source_view", "kit_git")]),
]
LONG = re.compile(r"\[(=*)\[")


def strip(src: str) -> str:
    """Luau source without comments and blank lines; strings stay whole."""
    out, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if c in "\"'`":
            j = i + 1
            while j < n and src[j] != c and src[j] != "\n":
                j += 2 if src[j] == "\\" else 1
            out.append(src[i:j + 1])
            i = j + 1
        elif c == "[" and (m := LONG.match(src, i)):
            end = src.find("]" + m.group(1) + "]", m.end())
            end = n if end < 0 else end + len(m.group(1)) + 2
            out.append(src[i:end])
            i = end
        elif src.startswith("--", i):
            m = LONG.match(src, i + 2)
            if m:
                end = src.find("]" + m.group(1) + "]", m.end())
                i = n if end < 0 else end + len(m.group(1)) + 2
            else:
                nl = src.find("\n", i)
                i = n if nl < 0 else nl
        else:
            out.append(c)
            i += 1
    return "\n".join(line.rstrip() for line in "".join(out).splitlines() if line.strip()) + "\n"


for name, files in GROUPS:
    raw = stripped = 0
    for path in files:
        data = open(path, "rb").read()
        raw += len(data)
        stripped += len(strip(data.decode()).encode())
    verdict = "warn" if raw > LIMIT * 0.9 else "info"
    print(f"{verdict} {name}: {raw} bytes ({raw / LIMIT:.2f}x the UI entry limit {LIMIT}), "
          f"{stripped} without comments ({stripped / LIMIT:.2f}x)")
PY
