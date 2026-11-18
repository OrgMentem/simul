#!/bin/bash
# Recommender ancestry only: disposable session data, no credentials or network.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -B - <<'PY'
import json
import pathlib
import runpy
import tempfile

helper = runpy.run_path("tools/cold_recommend.py")
entries = [
    {"type": "session", "id": "fixture-session"},
    {"type": "message", "id": "root", "parentId": None, "message": {"role": "user", "content": "Shared request"}},
    {"type": "message", "id": "chosen-user", "parentId": "root", "message": {"role": "user", "content": "Current request"}},
    {"type": "message", "id": "chosen-reply", "parentId": "chosen-user", "message": {"role": "assistant", "content": "Chosen reply"}},
    {"type": "message", "id": "abandoned-user", "parentId": "root", "message": {"role": "user", "content": "Unrelated request"}},
    {"type": "message", "id": "abandoned-reply", "parentId": "abandoned-user", "message": {"role": "assistant", "content": "Wrong last reply"}},
    {"type": "compaction", "id": "target", "parentId": "chosen-reply", "summary": "Selected summary"},
    {"type": "message", "id": "later", "parentId": "target", "message": {"role": "assistant", "content": "Later reply"}},
]
with tempfile.TemporaryDirectory(prefix="simul-cold-ancestry-") as directory:
    session = pathlib.Path(directory) / "branched.jsonl"
    session.write_text("\n".join(json.dumps(entry) for entry in entries) + "\n", encoding="utf-8")
    state = helper["decision_state"]({"session_file": str(session), "compaction_id": "target", "message": "Continue"})
    assert state["transcript"] == "USER: Shared request\nUSER: Current request\nAGENT: Chosen reply", state["transcript"]
    assert state["last_agent_reply"] == "Chosen reply", state["last_agent_reply"]
    assert state["summary"] == "Selected summary"
    assert state["new_message"] == "Continue"
print("ok   cold recommender: target ancestry excludes abandoned transcript and last reply")
judge = helper["judge_model"]
assert judge(None) == "typesafe/jev-1.14"
assert judge("openrouter/typesafe/jev-1.14") == "typesafe/jev-1.14"
assert judge("openrouter/typesafe/jev-2:high") == "typesafe/jev-2"
for selector in ("anthropic/claude-opus-5-5", "openrouter/", "openrouter/typesafe/", 7):
    try:
        judge(selector)
    except ValueError:
        continue
    raise AssertionError(selector)
print("ok   cold recommender: the judge is omp's judge role when it is a decisions model")
PY
