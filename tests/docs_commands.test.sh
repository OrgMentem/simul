#!/bin/bash
# The Install page names every command id the window half registers, says
# which of them keep a key on Linux and Windows (the desktop commands whose
# `keys` has no macOS condition in window.luau) and which ones the iPhone
# registers (the block that returns early for iOS). Keep the page in step.
set -eu
cd "$(dirname "$0")/.."

python3 -B - <<'PY'
import re
import sys
from pathlib import Path

source = Path("window.luau").read_text(encoding="utf-8")
install = Path("docs/install.md").read_text(encoding="utf-8")

# The iOS registration is the block that ends in an early `return`; every
# command after it is a desktop command.
start = source.find('if tern.runtime.os == "ios" then')
end = source.find("\n\treturn\nend", start)
if start < 0 or end < 0:
    sys.exit("FAIL window.luau no longer has an early iOS block; update this test")
ios_source, desktop_source = source[start:end], source[end:]


def commands(text):
    """The plain command ids of a source part, and those whose `keys` has no `if`."""
    ids, always_keyed = [], []
    # Every `tern.command({ ... })` block: its id and its `keys` line.
    for block in re.findall(r"tern\.command\(\{\n(.*?)\n\s*\}\)", text, flags=re.DOTALL):
        # A concatenated id (`"marker-" .. n`, `"fixture-" .. name`) is not a plain name.
        ident = re.search(r'\bid = "([^"]+)"(?! \.\.)', block)
        if ident is None or ident.group(1).startswith("fixture-"):
            continue
        keys = re.search(r"^\s*keys = (.*)$", block, flags=re.MULTILINE)
        ids.append(ident.group(1))
        if keys is not None and re.search(r"\bif\b", keys.group(1)) is None:
            always_keyed.append(ident.group(1))
    return ids, always_keyed


ios_ids, ios_keyed = commands(ios_source)
ids, always_keyed = commands(desktop_source)

# The marker commands are registered in a loop: marker-1 to marker-5.
count = re.search(r"local MARKERS = (\d+)", source)
if count is None or 'id = "marker-" ..' not in source:
    sys.exit("FAIL window.luau no longer registers the marker commands in a loop; update this test")
markers = int(count.group(1))

failures = []
for name in ids:
    if f"`{name}`" not in install:
        failures.append(f"docs/install.md does not name the command `{name}`")
if "`marker-1` to `marker-%d`" % markers not in install:
    failures.append("docs/install.md does not name `marker-1` to `marker-%d`" % markers)


def named(pattern):
    found = re.search(pattern, install)
    return None if found is None else sorted(re.findall(r"`([\w-]+)`", found.group(1)))


LIST = r"((?:`[\w-]+`(?:,\s+|\s+and\s+)?)+)"
desktop_said = named(r"On Linux and Windows, only " + LIST + r"\s+have a key")
if desktop_said is None:
    failures.append("docs/install.md does not say which commands have a key on Linux and Windows")
elif desktop_said != sorted(always_keyed):
    failures.append(
        "docs/install.md says %s have a key on Linux and Windows; window.luau gives one to %s"
        % (", ".join(desktop_said), ", ".join(sorted(always_keyed)))
    )

ios_said = named(r"On the iPhone, only " + LIST + r"\s+exist")
if ios_said is None:
    failures.append("docs/install.md does not say which commands the iPhone has")
elif ios_said != sorted(ios_ids):
    failures.append(
        "docs/install.md says the iPhone has %s; window.luau registers %s for iOS"
        % (", ".join(ios_said), ", ".join(sorted(ios_ids)))
    )
if ios_keyed:
    failures.append("window.luau gives an iOS command a key (%s); the page says it has none" % ", ".join(ios_keyed))

for line in failures:
    print("FAIL " + line, file=sys.stderr)
if failures:
    sys.exit(1)
print("ok docs/install.md names every command, the Linux and Windows keys and the iPhone's (%d commands)" % (len(ids) + markers))
PY
