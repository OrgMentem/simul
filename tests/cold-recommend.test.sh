#!/bin/bash
# Recommender only: disposable session data, a fake omp and a fake
# decisions answer; no credentials or network.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -B - <<'PY'
import contextlib
import io
import json
import os
import pathlib
import runpy
import subprocess
import sys
import tempfile
import urllib.request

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

# The whole request: the token's omp runs while the session is read, its key
# reaches the request, and a failed read ends that omp.
with tempfile.TemporaryDirectory(prefix="simul-cold-main-") as directory:
    root = pathlib.Path(directory)
    session = root / "branched.jsonl"
    session.write_text("\n".join(json.dumps(entry) for entry in entries) + "\n", encoding="utf-8")
    fake = root / "bin" / "omp"
    fake.parent.mkdir()
    fake.write_text("#!/usr/bin/env python3\nimport os, sys, time\nassert sys.argv[1:] == ['token', 'openrouter']\ntime.sleep(float(os.environ.get('FAKE_OMP_SLEEP', '0')))\nprint('fixture-key')\n", encoding="utf-8")
    fake.chmod(0o755)
    os.environ["PATH"] = str(fake.parent) + os.pathsep + os.environ["PATH"]
    sent = {}
    def urlopen(request, timeout):
        sent["authorization"] = request.get_header("Authorization")
        sent["model"] = json.loads(request.data)["model"]
        return io.BytesIO(json.dumps({"answers": {key: {"noul": 0.25} for key in helper["JEV_QUESTIONS"]}}).encode())
    urllib.request.urlopen = urlopen
    def recommend(compaction_id):
        sys.stdin = io.StringIO(json.dumps({"session_file": str(session), "compaction_id": compaction_id, "message": "Continue"}))
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            helper["main"]()
        return json.loads(out.getvalue())
    result = recommend("target")
    assert result["ok"] and [result[key] for key in helper["JEV_QUESTIONS"]] == [0.25, 0.25, 0.25], result
    assert sent == {"authorization": "Bearer fixture-key", "model": "typesafe/jev-1.14"}, sent
    print("ok   cold recommender: the token's omp key reaches the decisions request")
    os.environ["FAKE_OMP_SLEEP"] = "30"
    result = recommend("absent")
    assert result == {"ok": False, "error": "Cannot read the session, obtain the token or complete the decision"}, result
    left = subprocess.run(["pgrep", "-f", str(fake)], capture_output=True, text=True)
    if left.returncode == 0:
        subprocess.run(["pkill", "-f", str(fake)])
        raise AssertionError("the token's omp outlived a failed read")
    print("ok   cold recommender: a failed session read ends the token's omp")
PY
