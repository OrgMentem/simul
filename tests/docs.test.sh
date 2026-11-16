#!/bin/bash
# Keep the generated keys and every menu label in the user reference.
set -eu
cd "$(dirname "$0")/.."

python3 -B tools/keys-doc.py --check
python3 -B - <<'PY'
import ast
from pathlib import Path
import re
import sys

source = Path("lib/menus.luau").read_text(encoding="utf-8")
doc = Path("docs/reference/menus.md").read_text(encoding="utf-8")

# Tokenize strings and comments first, so commas in strings or nested calls
# (the origin(...) argument) cannot hide an item's second argument.
token = re.compile(
    r'''--\[(=*)\[.*?\]\1\]|--[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[A-Za-z_]\w*|[^\s]''',
    re.DOTALL,
)
tokens = [match.group() for match in token.finditer(source)
          if not match.group().startswith("--")]
labels = set()
items = 0
for i, value in enumerate(tokens):
    if value == "item" and tokens[i + 1:i + 2] == ["("] and tokens[i - 1:i] != ["function"]:
        items += 1
        depth = 0
        j = i + 2
        while j < len(tokens):
            value = tokens[j]
            if value == "," and depth == 0:
                break
            if value in ("(", "{", "["):
                depth += 1
            elif value in (")", "}", "]"):
                depth -= 1
            j += 1
        if j + 1 >= len(tokens) or not tokens[j + 1].startswith(('"', "'")):
            sys.exit("FAIL a menu label is not literal; extend the documentation check")
        # A concatenated label contributes its literal prefix, such as
        # "This session on " before the configured role and model.
        labels.add(ast.literal_eval(tokens[j + 1]))
    elif value == "label" and tokens[i + 1:i + 2] == ["="]:
        if i + 2 < len(tokens) and tokens[i + 2].startswith(('"', "'")):
            labels.add(ast.literal_eval(tokens[i + 2]))

if items == 0:
    sys.exit("FAIL no menu item calls found")


def plain(text):
    text = re.sub(r"<!--.*?-->", "", text, flags=re.DOTALL)
    text = re.sub(r"[`*_]", "", text)
    return " ".join(text.split()).casefold()


doc = plain(doc)
missing = sorted(label for label in labels if plain(label) not in doc)
if missing:
    for label in missing:
        print(f"FAIL docs/reference/menus.md lacks menu label: {label}", file=sys.stderr)
    sys.exit(1)
print(f"ok keys reference is current; menus reference covers {len(labels)} labels ({items} item calls)")
PY
