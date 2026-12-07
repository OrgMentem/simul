"""Check the shared plugin version or bump both manifests before a release."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import tomllib


VERSION = r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}"
ASSIGNMENT = re.compile(rf'(?m)^(version[ \t]*=[ \t]*"){VERSION}("[ \t]*(?:#[^\r\n]*)?\r?$)')


def version(path, text):
    value = tomllib.loads(text).get("version")
    if not isinstance(value, str) or not re.fullmatch(VERSION, value):
        raise ValueError(f"{path}: expected a version in MAJOR.MINOR.PATCH form")
    return value


def require_match(simul, spheres):
    if simul != spheres:
        raise ValueError(f"release versions differ: plugin.toml has {simul}; spheres/plugin.toml has {spheres}")
    return simul


def check_staged_spheres(root):
    # tern-release stages only the Spheres subtree. Read Simul from the same
    # commit, not the source checkout's current files or its live plugin.
    metadata = json.loads((root / ".tern-release.json").read_text())
    simul_text = subprocess.check_output([
        "git", "--no-replace-objects", "-C", metadata["repo"], "show", "--no-textconv",
        f'{metadata["commit"]}:plugin.toml',
    ], text=True)
    spheres_text = (root / "plugin.toml").read_text()
    return require_match(version("plugin.toml", simul_text), version("spheres/plugin.toml", spheres_text))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--bump", metavar="VERSION")
    mode.add_argument("--staged-spheres", action="store_true")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    if args.dry_run and args.bump is None:
        parser.error("--dry-run requires --bump")
    if args.staged_spheres:
        print(check_staged_spheres(args.root))
        return

    paths = [args.root / path for path in ("plugin.toml", "spheres/plugin.toml")]
    texts = [path.read_bytes().decode() for path in paths]
    current = require_match(*(version(path, text) for path, text in zip(paths, texts)))
    if args.bump is None:
        print(current)
        return
    target = args.bump
    if not re.fullmatch(VERSION, target):
        raise ValueError(f"{target}: expected a version in MAJOR.MINOR.PATCH form")
    if tuple(map(int, target.split("."))) <= tuple(map(int, current.split("."))):
        raise ValueError(f"{target}: the new version must be greater than {current}")

    updates = []
    for path, text in zip(paths, texts):
        updated, count = ASSIGNMENT.subn(lambda m: f"{m[1]}{target}{m[2]}", text, count=1)
        if count != 1 or version(path, updated) != target:
            raise ValueError(f"{path}: cannot replace one top-level version line")
        updates.append(updated.encode())
    for path, data in zip(paths, updates):
        if not args.dry_run:
            path.write_bytes(data)
        print(f"{path.relative_to(args.root)}: {current} -> {target}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        sys.exit(f"release version: {exc}")
