"""Cold-return judgments. Rendering matches prototype/cold/bench5.py, without imports or network at import time."""
import json
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request

JEV_QUESTIONS = {
    "missing": {"type": "noul", "instructions": "A coding agent's `transcript` will be replaced by `summary` plus its most recent turns (ending with `last_agent_reply`). Does `new_message` need details from `transcript` that are missing from both `summary` and `last_agent_reply`?"},
    "worse": {"type": "noul", "instructions": "A coding agent's `transcript` will be replaced by `summary` plus its most recent turns (ending with `last_agent_reply`). Would the agent handle `new_message` worse with only `summary` and its most recent turns than with the full `transcript`?"},
    "unrecoverable": {"type": "noul", "instructions": "A coding agent's `transcript` will be replaced by `summary` plus its most recent turns. Does `new_message` need a decision, plan, preference or result from `transcript` that is missing from `summary` and that the agent could not read back from the project's files, git history or pull requests?"},
}

# omp's `judge` role picks the decisions model. OpenRouter's decisions API
# serves only TypeSafe's models, so a judge on another model gives no verdict
# (the block's names-and-paths rule decides alone); no judge role keeps Jev.
DEFAULT_JUDGE = "typesafe/jev-1.14"

def judge_model(selector):
    if selector is None:
        return DEFAULT_JUDGE
    if not isinstance(selector, str):
        raise ValueError("The judge role is not a model selector")
    model = selector.split(":", 1)[0]
    if model.startswith("openrouter/"):
        model = model[len("openrouter/"):]
    if not model.startswith("typesafe/") or len(model) <= len("typesafe/"):
        raise ValueError("The judge role is not a decisions model")
    return model


def text_of(message):
    content = message.get("content")
    if isinstance(content, str):
        return content.strip()
    if not isinstance(content, list):
        return ""
    return "\n".join(p.get("text", "") for p in content if isinstance(p, dict) and p.get("type") == "text" and isinstance(p.get("text"), str)).strip()

def render_full(entries, cap=700_000):
    out = []
    for entry in entries:
        if entry.get("type") != "message":
            continue
        message = entry["message"]
        role = message.get("role")
        if role == "user":
            out.append("USER: " + text_of(message)[:4000])
        elif role == "assistant":
            text = text_of(message)
            if text:
                out.append("AGENT: " + text[:4000])
            for part in message.get("content") or []:
                if isinstance(part, dict) and part.get("type") == "toolCall":
                    out.append(f"CALL {part.get('name')}: {json.dumps(part.get('arguments'), ensure_ascii=False)[:300]}")
        elif role == "toolResult":
            out.append("RESULT: " + text_of(message)[:300])
    text = "\n".join(out)
    return text if len(text) <= cap else "[… older part cut …]\n" + text[-cap:]


def decision_state(request):
    if not isinstance(request, dict) or not all(isinstance(request.get(k), str) and request[k] for k in ("session_file", "compaction_id")) or not isinstance(request.get("message"), str):
        raise ValueError("Expected session_file, compaction_id and message strings")
    by_id = {}
    compaction = None
    with open(request["session_file"], encoding="utf-8") as source:
        for line in source:
            if not line.strip():
                continue
            entry = json.loads(line)
            if entry.get("type") == "compaction" and entry.get("id") == request["compaction_id"]:
                compaction = entry
                break
            if isinstance(entry.get("id"), str):
                by_id[entry["id"]] = entry
    if compaction is None:
        raise ValueError("Compaction entry not found")
    entries = []
    seen = {compaction["id"]}
    parent = compaction.get("parentId")
    while parent is not None:
        if parent in seen:
            raise ValueError("Compaction ancestry contains a cycle")
        ancestor = by_id.get(parent)
        if ancestor is None:
            raise ValueError("Compaction ancestor not found")
        seen.add(parent)
        entries.append(ancestor)
        parent = ancestor.get("parentId")
    entries.reverse()
    last_reply = next((text_of(e["message"]) for e in reversed(entries) if e.get("type") == "message" and e.get("message", {}).get("role") == "assistant" and text_of(e["message"])), "")
    return {
        "transcript": render_full(entries),
        "summary": (compaction.get("summary") or "")[:15000],
        "last_agent_reply": last_reply[-4000:],
        "new_message": request["message"][:6000],
    }


def main():
    started = time.monotonic()
    def timed_out(_signum, _frame):
        raise TimeoutError("Cold recommendation exceeded 20 seconds")
    signal.signal(signal.SIGALRM, timed_out)
    signal.setitimer(signal.ITIMER_REAL, 20)
    token_run = None
    try:
        request_in = json.load(sys.stdin)
        model = judge_model(request_in.get("judge") if isinstance(request_in, dict) else None)
        # omp's start is most of the token's cost (about 0.14 s), so it runs
        # while the session is read; the message waits for both.
        # Never forward token stderr or exception text: either can contain credentials.
        token_run = subprocess.Popen(["omp", "token", "openrouter"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        state = decision_state(request_in)
        token, _ = token_run.communicate(timeout=max(0.01, 20 - (time.monotonic() - started)))
        if token_run.returncode or not token.strip():
            raise ValueError("OpenRouter token unavailable")
        body = json.dumps({"model": model, "state": state, "questions": JEV_QUESTIONS}).encode()
        request = urllib.request.Request("https://openrouter.ai/api/alpha/decisions", data=body, headers={
            "Authorization": "Bearer " + token.strip(),
            "Content-Type": "application/json",
            "TypeSafe-Danger-Zone-Long-Context": "true",
        })
        with urllib.request.urlopen(request, timeout=max(0.01, 20 - (time.monotonic() - started))) as response:
            answers = json.load(response)["answers"]
        result = {"ok": True}
        for key in JEV_QUESTIONS:
            probability = answers[key]["noul"]
            if isinstance(probability, bool) or not isinstance(probability, (int, float)) or not 0 <= probability <= 1:
                raise ValueError("Invalid decision probability")
            result[key] = probability
        result["ms"] = round((time.monotonic() - started) * 1000)
    except (TimeoutError, subprocess.TimeoutExpired):
        result = {"ok": False, "error": "Cold recommendation exceeded 20 seconds"}
    except urllib.error.HTTPError as error:
        result = {"ok": False, "error": "OpenRouter HTTP " + str(error.code)}
    except (ValueError, OSError, KeyError, TypeError):
        result = {"ok": False, "error": "Cannot read the session, obtain the token or complete the decision"}
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
        # A failed read or a timeout must not leave omp running.
        if token_run is not None and token_run.poll() is None:
            token_run.kill()
            token_run.wait()
    print(json.dumps(result, separators=(",", ":")))


if __name__ == "__main__":
    main()
