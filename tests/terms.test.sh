#!/bin/bash
# Keep one word for each idea in what Simul shows you. CONTEXT.md names each
# term and the words to avoid for it (`_Avoid_:`). This test checks the
# documentation pages and the text in Simul's Luau sources against those
# words, and checks that every avoided word has a rule here or a reason why
# words alone cannot judge it. A new glossary entry fails here until you
# place each of its avoided words.
set -eu
cd "$(dirname "$0")/.."

python3 -B - <<'PY'
from pathlib import Path
import html
import re
import sys

# A split term: another word for a glossary term. A muddied term: a glossary
# word used in a sense the glossary gives to another term. Each rule covers
# (term, avoided word) pairs of CONTEXT.md, so it cannot drift from it.
# `skip`: source files where the words are not Simul's own text.
RULES = [
    dict(covers=[("You", "user")], pattern=r"\b(?:the|a|each|every|your|our|any) users?\b", case=True,
         skip={"contracts.luau": "the classifier's prompt speaks to a model about the person",
               "reasons.luau": "the classifier's prompt speaks to a model about the person",
               "omp_words.luau": "matches omp's own words"}),
    dict(covers=[("You", "operator")], pattern=r"\boperators?\b(?! *[=(])"),
    dict(covers=[("Simul", "roster"), ("Simul", "dashboard")], pattern=r"\b(?:rosters?|dashboards?)\b"),
    # A turn starts; you open a new agent; an agent spawns one.
    dict(covers=[("New agent", "start"), ("New agent", "launch"), ("Spawn", "start"), ("Spawn", "launch"), ("Spawn", "create")],
         pattern=r"\b(?:start|launch|creat)(?:s|ed|ing|es|e)? (?:(?:a|an|another|the|one|new|your|omp) )*agents?\b"),
    dict(covers=[("Parent", "creator"), ("Parent", "spawner")], pattern=r"\b(?:creator|spawner)s?\b"),
    dict(covers=[("Child", "sub-agent")], pattern=r"\bsub-agents?\b"),
    dict(covers=[("Reports to", "report line")], pattern=r"\breport lines?\b"),
    dict(covers=[("Reports to", "supervisor"), ("Lead", "supervisor"), ("Lead", "coordinator"), ("Lead", "orchestrator")],
         pattern=r"\b(?:supervisor|coordinator|orchestrator)s?\b"),
    # A credential helper is Git's own term, always written in full.
    dict(covers=[("Worker", "helper"), ("Worker", "subordinate")], pattern=r"\b(?:(?<!credential )helper|subordinate)s?\b"),
    dict(covers=[("Crew", "team"), ("Crew", "cluster")], pattern=r"\b(?:teams?|clusters?)\b"),
    dict(covers=[("Crew member", "participant")], pattern=r"\bparticipants?\b"),
    dict(covers=[("Released worker", "loose child"), ("Released worker", "loose crew"), ("Released worker", "orphan"), ("Released worker", "stale crew")],
         pattern=r"\b(?:loose (?:child(?:ren)?|crews?|workers?)|orphan(?:s|ed)?|stale crews?)\b"),
    dict(covers=[("Released worker", "leftover")], pattern=r"\bleftover (?:agents?|children|child|workers?)\b"),
    dict(covers=[("Leave crew", "take over"), ("Leave crew", "co-opt"), ("Leave crew", "adopt"), ("Leave crew", "detach")],
         pattern=r"\b(?:takes? over|took over|co-opt\w*|adopt\w*|detach\w*)\b"),
    dict(covers=[("Join crew", "give back"), ("Join crew", "hand back"), ("Join crew", "hand over")],
         pattern=r"\b(?:give|gives|gave|hand|hands|handed) (?:\w+ )?(?:back|over) to (?:its|the|a) (?:lead|parent|crew)\b"),
    # omp's /handoff compacts a context; one agent's text to another is a message.
    dict(covers=[("Message", "handoff")],
         pattern=r"\b(?:took|take|takes|taken|unanswered|send|sends|sent)\b(?: \w+){0,2} handoffs?\b|\bhandoffs? (?:to|from|never)\b"),
    dict(covers=[("Message", "one-shot")], pattern=r"\bone-shot\b"),
    dict(covers=[("Turn sender", "started by")], pattern=r"\bstarted by\b"),
    dict(covers=[("Agent wait", "dependency")], pattern=r"\bdependenc(?:y|ies)\b"),
    dict(covers=[("Cancelled message", "withdrawn")], pattern=r"\bwithdr[ae]wn?\b"),
    dict(covers=[("Land", "mark as done"), ("Dismiss", "mark as done")], pattern=r"\bmark(?:s|ed)? (?:\w+ )?as done\b"),
    dict(covers=[("Close", "kill")], pattern=r"\bkill(?:s|ed|ing)? (?:the |an |its |this )?(?:agent|pane|session)s?\b"),
    dict(covers=[("Find", "search"), ("Find", "filter")], pattern=r"\b(?:search|filter) (?:field|box|bar)\b"),
    dict(covers=[("Cleanup duty", "ownership")], pattern=r"\bownership\b",
         skip={"focus.luau": "a table of window leases, not agents"}),
    dict(covers=[("Layer", "lens"), ("Layer", "integration"), ("Layer source", "integration")],
         pattern=r"\b(?:lens(?:es)?|integrations?)\b",
         skip={"logo_files.luau": "folder names in the user's projects"}),
    dict(covers=[("Focus", "lens")], pattern=r"\b(?:focus lens|focus lenses)\b"),
    dict(covers=[("Sphere", "area"), ("Other", "no area")],
         pattern=r"\bno area\b|\bno areas configured\b|\b(?:shown|choose|open|close|selected|matching) areas\b|\b(?:area rows?|areas file)\b|^Areas?$",
         labels=True),
    dict(covers=[("Other", "unplaced"), ("Other", "uncategorized")],
         pattern=r"\b(?:unplaced|uncategorized) projects?\b|^(?:Unplaced|Uncategorized)$", labels=True),
    # Repository cards are valid; only the old name for the setting is not.
    dict(covers=[("Discovery", "repository cards")], labels=True,
         pattern=r"\brepository cards (?:setting|switch|toggle)\b"
                 r"|\b(?:setting|switch|toggle):?\s+repository cards\b"
                 r"|\bSettings\s*[→›](?:[^→›]*[→›])*\s*repository cards\b"
                 r"|^\|\s*repository cards\s*\|\s*(?:on|off)\s*\|"),
    dict(covers=[("Discovery", "repository cards")], suffix=".luau", pattern=r"^repository cards$"),
    dict(covers=[("Repository card", "repo card")], pattern=r"\brepo cards?\b"),
    dict(covers=[("Discovery", "autodiscovery"), ("Restricted list", "private list"),
                 ("Restricted list", "gated list"), ("Restricted list", "allow list")],
         pattern=r"\b(?:auto[- ]?discovery|(?:private|gated|allow) lists?)\b"),
    dict(covers=[("Edit spheres", "Arrange"), ("Edit spheres", "organise")],
         pattern=r"^Arrange$|\borganise (?:spheres|projects)\b", labels=True),
    dict(covers=[("Suggestion", "recommendation"), ("Suggestion", "proposal")],
         pattern=r"\bauto-add (?:recommendations?|proposals?)\b"),
    dict(covers=[("Kit", "bundle editor"), ("Kit", "kit out")], pattern=r"\b(?:bundle editors?|kit out)\b"),
    dict(covers=[("Arena", "projects view")], pattern=r"\bprojects view\b"),
    dict(covers=[("Weight", "rank"), ("Weight", "score")], pattern=r"\b(?:rank(?:s|ed|ing)?|scores?)\b"),
]

# A broad word where a specific one fits: the rule's word in a sentence that
# also names one of the `near` roles means that role, so name it.
SENTENCE_RULES = [
    dict(covers=[("Child", "member"), ("Worker", "member")], pattern=r"\bmembers?\b",
         near=r"\b(?:leads?|workers?|parents?|child|children)\b",
         advice="a crew member is any agent of a crew; this sentence names a role, so say lead or worker"),
]

# Avoided words that are common words with other senses here, so only a
# reader can tell a split from a fair use.
CONTEXT_ONLY = {
    ("You", "owner"): "a file's owner",
    ("New agent", "spawn"): "an agent can spawn another agent; you open a new agent",
    ("Parent", "root"): "folder roots, a root process",
    ("Child", "spawn"): "a spawn is the act of opening a child, not the child",
    ("Subagent", "child"): "a crew term of its own",
    ("Subagent", "worker"): "a crew term of its own",
    ("Job", "run"): "a verb everywhere",
    ("Job", "process"): "an operating-system process",
    ("Reports to", "owner"): "a file's owner",
    ("Lead", "root"): "folder roots, a root process",
    ("Crew", "group"): "the request groups",
    ("Report", "reply"): "a reply answers a message",
    ("Report", "result"): "a job's or a check's result",
    ("Report", "summary"): "a session's summary",
    ("Released worker", "leftover"): "leftover worktrees; the rule checks leftover agents",
    ("Released worker", "loose"): "loose content in a form, a loose indent; the rule checks loose workers",
    ("Unreported worker", "unfinished"): "a common word",
    ("Unreported worker", "pending worker"): "no such phrase in Simul; nothing to check",
    ("Move to project", "move"): "a common verb; the entry and the docs name the project",
    ("Move to project", "move folder"): "the folder move's own button",
    ("Leave crew", "claim"): "a tracker's claim on an issue",
    ("Join crew", "attach"): "attaching an image",
    ("Join crew", "assign"): "a common verb",
    ("Message", "ask/tell"): "the request groups decide and tell",
    ("Sender", "from"): "a common word",
    ("Sender", "origin"): "a common word",
    ("Turn sender", "from"): "a common word",
    ("Agent wait", "link"): "web links and Tern's link route",
    ("Agent wait", "bind"): "key bindings",
    ("Agent wait", "wait"): "the wait group and an agent that waits",
    ("Cancelled message", "not started"): "Simul's label for a message nobody started on",
    ("Cancelled message", "dropped"): "a common word",
    ("Land", "finish"): "a turn finishes",
    ("Land", "wrap up"): "the wrap up quick action",
    ("Land", "ship"): "the ship quick action",
    ("Close", "dismiss"): "Dismiss is a term of its own",
    ("Close", "remove"): "removing folders, images and worktrees",
    ("Dismiss", "done"): "a turn is done",
    ("Dismiss", "close"): "Close is a term of its own",
    ("Dismiss", "snooze"): "snooze sets a time",
    ("Cleanup duty", "responsibility"): "fine with what it is for",
    ("Layer", "source"): "fine with what it supplies",
    ("Layer", "plugin"): "Tern plugins",
    ("Layer source", "plugin"): "Tern plugins",
    ("Shelf", "trash"): "the macOS Trash, where Delete sends a shelved item",
    ("Shelf", "archive"): "a common word",
    ("Shelf", "disabled"): "an MCP entry's enabled: false and omp's disabled settings",
    ("Learned", "managed"): "omp's word, its folder `managed-skills` and managed settings",
    ("Arena", "kit view"): "a common phrase until Kit ships",
    ("Kit folder", "store"): "a common word, and omp's stores",
    ("Kit folder", "repo"): "a Git repository, which the Kit folder may be",
    ("Kit folder", "registry"): "omp's and the layers' registries",
    ("Managed elsewhere", "external"): "a common word",
    ("Managed elsewhere", "read-only"): "files and fields can be read-only",
    ("Managed elsewhere", "locked"): "a lock marks a restricted list; files are locked while written",
    ("Layer source", "provider"): "the programs you install, and model providers",
    ("Run", "process"): "an operating-system process",
    ("Run", "job"): "omp's background jobs",
    ("Run", "task"): "omp's tool and tracker tasks",
    ("Run", "service"): "a common word",
    ("Fact", "bit"): "the layer contract's `bits` key",
    ("Fact", "badge"): "reason and version badges",
    ("Fact", "chip"): "a chip turns a layer on",
    ("Pivot", "mode"): "a common word",
    ("Pivot", "view"): "Agents and Projects are the views",
    ("Pivot", "layout"): "the phone layout",
    ("Sphere", "group"): "Simul groups project cards and has request groups",
    ("Sphere", "domain"): "omp domains are a source for an import",
    ("Sphere", "space"): "available room and macOS Spaces",
    ("Sphere", "workspace"): "a working environment outside Simul",
    ("Projects folder", "base"): "a base branch or URL",
    ("Host", "home"): "the home folder",
    ("Host", "machine"): "the computer itself, or a state machine",
    ("Host", "node"): "a node of a picture or a tree",
    ("Host", "server"): "a program that serves, such as a development server",
    ("Projects folder", "home"): "the home folder",
    ("Projects folder", "root"): "a Git or project root need not be a projects folder",
    ("Auto-add", "rule"): "an omp rule is a bundle item",
    ("Auto-add", "filter"): "Find filters the rows it shows",
    ("Auto-add", "signal"): "a signal can describe the fact that an auto-add reads",
    ("Suggestion", "inbox"): "the message inbox",
    ("Placed by hand", "pinned"): "you can pin a command",
    ("Placed by hand", "locked"): "the file can have a lock",
    ("Placed by hand", "override"): "an override of the current Focus choice",
    ("Placed by hand", "manual"): "other tasks can also be manual",
    ("Project", "repo"): "a Git repository need not have a project card",
    ("Project", "workspace"): "a working environment outside Simul",
    ("Project", "directory"): "a folder need not have a project card",
    ("Discovery", "scan"): "a program can scan files",
    ("Repository card", "suggestion"): "a proposed auto-add has its own term",
    ("Edit spheres", "edit mode"): "other editors can have their own modes",
    ("Move", "place"): "a project can be placed by hand",
    ("Move", "assign"): "a common verb",
    ("Move", "file"): "a common word",
    ("Move", "move folder"): "the label for moving a folder on disk",
    ("Folder move", "move"): "you can move a project between spheres",
    ("Folder move", "relocate"): "a program can relocate its own files",
    ("Folder move", "rename"): "renaming a sphere or a file does not move a project to another folder",
    ("Bundle", "pack"): "Git packs are not bundles of agent items",
    ("Bundle", "profile"): "an omp profile has its own settings and extension folder",
    ("Bundle", "plugin"): "Tern plugins",
    ("Kit", "reach"): "a common verb, and a CLI flag and key",
    ("Also use", "inherit"): "subagents can inherit a session policy",
    ("Also use", "import"): "the command imports spheres from another file",
    ("Also use", "include"): "a common verb",
    ("List", "limit"): "limits on size or time, and the Known limits page",
    ("List", "grant"): "a permission grant",
    ("List", "group"): "Simul groups project cards and has request groups",
    ("List", "policy"): "a policy combines lists across spheres",
    ("Allow", "grant"): "a permission grant",
    ("Allow", "enable"): "enabling an extension or setting",
    ("Allow", "permit"): "a permission can come from outside the spheres file",
    ("Deny", "limit"): "limits on size or time, and the Known limits page",
    ("Deny", "block"): "blocked is an agent's reason or the result of a deny",
    ("Deny", "remove"): "removing a sphere, tool or file",
    ("Focus", "mode"): "other modes, config keys and names used by the operating system",
    ("Shown spheres", "focus"): "Apple's Focus and the focus file",
    ("Shown spheres", "scope"): "the scope of a request or setting",
    ("Shown spheres", "view"): "Agents and Projects are views; a sphere can be in view",
    ("Preset", "role"): "omp model roles",
    ("Preset", "profile"): "omp profiles",
    ("Mid-turn request", "interruption"): "you can interrupt a turn",
    ("Mid-turn request", "blocker"): "a blocked to-do's blocker, which the blocked reason shows",
    ("Interrupted by a restart", "cut off"): "Tern can cut off a long menu",
    ("Interrupted by a restart", "hibernated"): "Tern hibernates an idle pane",
    ("Weight", "priority"): "a tracker's own word",
    ("Weight", "needs you"): "the lane",
    ("Weight", "urgent"): "queue order",
    ("Weight", "worst"): "a common word",
    ("Quiet", "hidden"): "a common word",
    ("Quiet", "muted"): "the muted tone",
    ("Quiet", "snoozed"): "you snooze agents",
    ("Layer view", "style"): "a common word",
    ("Layer view", "layout"): "the phone layout",
    ("Layer view", "mode"): "a common word",
    ("Sheet", "settings"): "Simul's own sheet",
    ("Sheet", "config"): "omp's and the tools' own config",
    ("Sheet", "menu"): "Simul's menus",
}

failures = 0


def fail(message):
    global failures
    failures += 1
    print("FAIL " + message, file=sys.stderr)


# The glossary: each term's avoided words, without their notes in brackets.
glossary = {}
context = Path("CONTEXT.md").read_text(encoding="utf-8")
for term, items in re.findall(r"^\*\*(.+?)\*\*[^\n]*:\n(?:.+\n)*?_Avoid_: ((?:.+\n?)+?)(?=\n|\Z)", context, re.M):
    words, depth, current = [], 0, ""
    for ch in items.replace("\n", " "):
        depth += ch == "("
        depth -= ch == ")"
        if ch == "," and depth == 0:
            words.append(current)
            current = ""
        else:
            current += ch
    words.append(current)
    glossary[term] = {re.sub(r"\s*\(.*\)\s*$", "", w.strip()) for w in words}

pairs = {(term, word) for term, words in glossary.items() for word in words}
covered = {}
for rule in RULES + SENTENCE_RULES:
    for pair in rule["covers"]:
        if pair not in pairs:
            fail(f"tests/terms.test.sh: rule covers {pair}, which CONTEXT.md does not avoid")
        covered[pair] = True
for pair in CONTEXT_ONLY:
    if pair not in pairs:
        fail(f"tests/terms.test.sh: CONTEXT_ONLY lists {pair}, which CONTEXT.md does not avoid")
for pair in sorted(pairs):
    if pair not in covered and pair not in CONTEXT_ONLY:
        fail(f"CONTEXT.md: {pair[0]} avoids {pair[1]!r}: add a rule or a CONTEXT_ONLY reason in tests/terms.test.sh")


def doc_lines(path):
    text = path.read_text(encoding="utf-8")
    if path.suffix == ".svg":
        texts = re.findall(r"<text\b[^>]*>(.*?)</text>", text, flags=re.DOTALL)
        return [html.unescape(re.sub(r"<[^>]+>", "", t)) for t in texts]
    text = re.sub(r"<!--.*?-->", lambda m: "\n" * m.group().count("\n"), text, flags=re.DOTALL)
    # Code spans name things as they are spelled (`agent:roster`).
    return [re.sub(r"`[^`]*`", "``", line) for line in text.splitlines()]


def markdown_label(line):
    line = re.sub(r"^#{1,6}[ \t]+|[ \t]+#+$", "", line.strip())
    return re.sub(r"(\*{1,3}|_{1,3})(?=\S)(.+?\S|\S)\1(?!\w)", r"\2", line)


def luau_strings(path):
    """The one-line string literals of a Luau file that hold words, with
    their line numbers; comments, shell scripts, log lines and errors (they
    name the host's modules for whoever reads tern.log) left out."""
    src = path.read_text(encoding="utf-8")
    out, i, line, n = [], 0, 1, len(src)
    while i < n:
        if src.startswith("--", i):
            long = re.match(r"--\[(=*)\[", src[i:i + 40])
            end = src.find("]" + long.group(1) + "]", i) if long else src.find("\n", i)
            end = n if end < 0 else end
            line += src.count("\n", i, end)
            i = end + (len(long.group(1)) + 2 if long else 0)
            continue
        ch = src[i]
        long = re.match(r"\[(=*)\[", src[i:i + 40])
        if ch in "\"'`" or long:
            if long:
                close = "]" + long.group(1) + "]"
                end = src.find(close, i + len(close))
                body, step = src[i + len(close):end], len(close)
            else:
                j = i + 1
                while j < n and src[j] != ch and src[j] != "\n":
                    j += 2 if src[j] == "\\" else 1
                end, body, step = j, src[i + 1:j], 1
            start = src.rfind("\n", 0, i) + 1
            logged = re.search(r"\b(?:tern\.log\.\w+|error|print|warn\w*)\s*\(", src[start:i])
            # The converter must read the v1 key and replace it with the v2 key.
            v1_key = path == Path("lib/spheres.luau") and body == "areas" and (
                src[start:src.find("\n", end)].strip() in {
                    'local legacy = J.get(tree, "areas")',
                    'elseif key == "areas" then J.set(out, "spheres", spheres)',
                }
            )
            if not logged and not v1_key and "\n" not in body and "\\n" not in body:
                if re.search(r"[A-Za-z]{2,} [A-Za-z]{2,}", body):
                    out.append((line, body, False))
                elif re.fullmatch(r"[A-Za-z]{2,}", body.strip()):
                    out.append((line, body.strip(), True))
            line += src.count("\n", i, end)
            i = end + step
            continue
        line += ch == "\n"
        i += 1
    return out


texts, labels = [], []
for path in sorted(Path("docs").rglob("*.md")) + sorted(Path("docs/assets/diagrams").glob("*.svg")):
    if path == Path("docs/changelog.md"):
        continue
    texts += [(path, number, line) for number, line in enumerate(doc_lines(path), 1)]
for path in sorted(Path("lib").glob("*.luau")) + sorted(Path(".").glob("*.luau")):
    if path.name == "tern.d.luau":
        continue
    for number, body, label_only in luau_strings(path):
        (labels if label_only else texts).append((path, number, body))


def sentences(units):
    """Sentences with the line each starts on. A docs paragraph runs over
    lines until a blank line, heading, table row or list item; a string
    literal is a unit of its own."""
    out, para = [], []

    def flush():
        if not para:
            return
        path, text, starts = para[0][0], "", []
        for _, number, line in para:
            starts.append((len(text), number))
            text += line.strip() + " "
        for found in re.finditer(r"[^.!?]+[.!?]?", text):
            number = max(n for offset, n in starts if offset <= found.start())
            out.append((path, number, found.group()))
        para.clear()

    for path, number, line in units:
        joins = path.suffix == ".md" and para and para[-1][0] == path and para[-1][1] == number - 1
        new_unit = not line.strip() or re.match(r"\s*(?:#|\||- |\d+\. )", line)
        if not joins or new_unit:
            flush()
        if line.strip():
            para.append((path, number, line))
        if path.suffix != ".md":
            flush()
    flush()
    return out


for rule in SENTENCE_RULES:
    pattern, near = re.compile(rule["pattern"], re.IGNORECASE), re.compile(rule["near"], re.IGNORECASE)
    for path, number, sentence in sentences(texts):
        match = pattern.search(sentence)
        if match and near.search(sentence):
            fail(f"{path}:{number}: {match.group()!r} beside {near.search(sentence).group()!r}: {rule['advice']}")
for rule in RULES:
    pattern = re.compile(rule["pattern"], 0 if rule.get("case") else re.IGNORECASE)
    skip = rule.get("skip", {})
    suffix = rule.get("suffix")
    terms = sorted({term for term, _ in rule["covers"]})
    for path, number, line in (texts + labels if rule.get("labels") else texts):
        if path.name in skip:
            continue
        if suffix and path.suffix != suffix:
            continue
        if rule.get("labels") and path.suffix == ".md":
            line = markdown_label(line)
        match = pattern.search(line)
        if match:
            fail(f"{path}:{number}: {match.group()!r}: CONTEXT.md says {' or '.join(terms)}")

if failures:
    sys.exit(f"{failures} problems with the terms of CONTEXT.md")
print(f"ok {len(texts) + len(labels)} lines use CONTEXT.md's terms ({len(RULES) + len(SENTENCE_RULES)} rules, {len(CONTEXT_ONLY)} words left to a reader)")
PY
