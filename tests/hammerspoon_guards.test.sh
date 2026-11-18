#!/bin/bash
# Mutate temporary source copies only. Every guard must make a real test fail.
set -euo pipefail
cd "$(dirname "$0")/.."
bash tests/hammerspoon.test.sh >/dev/null
bash tests/hammerspoon_lua54.test.sh >/dev/null
python3 - <<'PY'
from pathlib import Path
import os
import subprocess
import tempfile

source = Path('hammerspoon/simul.lua').read_text()
guards = [
    ('schema', 'state.schema == 2', 'true', 'gate another schema'),
    ('live', 'state.live == true', 'true', 'gate live false'),
    ('focus signal', 'type(state.focus) == "table"', 'true', 'gate no focus'),
    ('freshness', 'now - state.at <= stale_after', 'true', 'gate stale at'),
    ('at type', 'finite(state.at) and now - state.at <= stale_after', 'now - state.at <= stale_after', 'gate no at'),
    ('false switch', 'if setting ~= FOCUS_AUTO then return false end', 'if setting ~= FOCUS_AUTO then return true end', 'switch false'),
    ('auto-only resources', 'if M.config.focus == FOCUS_AUTO then\n    local check', 'if true then\n    local check', 'switch false'),
    ('export folder exists', 'if hs.fs.attributes(folder, "mode") ~= "directory" then', 'if false then', 'missing export: no watcher before folder exists'),
    ('export watcher retry', '    focus_watch_export()\n    state =', '    if not M.focus_waiting then focus_watch_export() end\n    state =', 'missing export: gate timer starts export watcher'),
    ('export watcher dedup', 'if M.focus_export_watch then return end', '-- create another watcher', 'missing export: reuse existing watcher'),
    ('export wait line once', 'if not M.focus_waiting then', 'if true then', 'missing export: waiting and closed lines only once'),
    ('export wait text', 'M.log.i(M.text.waiting)', 'M.log.i("hard-coded wait")', 'missing export: waiting line'),
    ('export gate polling', 'hs.timer.doEvery(M.config.focus_gate_every, check)', 'hs.timer.doEvery(M.config.focus_gate_every, function() end)', 'missing export: gate timer opens gate without event'),
    ('callback gate', '  focus_update_gate()\n  if not M.focus_open', '  -- no gate check\n  if not M.focus_open', 'source callback rechecks gate'),
    ('unchanged source', 'local first, same = state.last == nil, state.last == signature', 'local first, same = state.last == nil, false', 'writer: unchanged source'),
    ('first look', 'elseif first and existing and M.focus_text(existing, 0) == M.focus_text(value, 0) then', 'elseif false then', 'writer: first look compares file'),
    ('writer ownership', 'if not existing or not existing.mode or not focus_owned(raw.by) then return false end', 'if not existing or not existing.mode then return false end', 'writer: cannot-name leaves another writer'),
    ('clear own unknown mode', 'if not existing or not existing.mode or not focus_owned(raw.by) then return false end', 'if true then return false end', 'writer: cannot-name clears own mode'),
    ('legacy writer ownership', 'if by == "agent-radar-hammerspoon" then return true end', 'if false then return true end', 'writer: cannot-name clears legacy owned mode'),  # rename transition (Agent Radar → Simul): remove in phase 3
    ('retain modes', 'modes = value.modes or existing.modes', 'modes = value.modes', 'writer: failed read preserves modes'),
    ('retain looks', 'looks = value.looks or existing.looks', 'looks = value.looks', 'writer: failed read preserves looks'),
    ('retry first failure', 'if value.error and not confirmed then return "retry" end', 'if false then return "retry" end', 'writer: failed read requests delayed retry'),
    ('retry delay', 'focus_retry_after = 0.5', 'focus_retry_after = 0.1', 'retry: no clear before 0.5 seconds'),
    ('retry event shield', 'if M.focus_retry_timer then return end -- events cannot shorten the retry', '-- events can read again', 'retry: events do not read during delay'),
    ('state log dedup', 'if M.focus_status == status then return end', '-- repeat status', 'gate no file: no repeated console line'),
    ('console text table', 'M.log.i(M.text[status])', 'M.log.i("hard-coded line")', 'gate no file: closed line'),
    ('last good observation', '    state.failure = failure', '    state.failure = failure\n    state.last = nil', 'recovery: unchanged source keeps another writer'),
    ('restore only own clear', 'if not existing or not focus_owned(raw.by) or M.focus_text(existing, 0) ~= cleared then return false end', 'if not existing then return false end', 'recovery: another writer after our clear still wins'),
    ('first recovery ownership', 'if cleared and (same or first) then', 'if same then', 'first recovery: external replacement prevents restore'),
    ('identifier mapping', 'else result.mode = mode.name end', 'else result.mode = id end', 'parser: active identifier maps to name'),
    ('sorted names', '  table.sort(result.modes)', '  -- no name ordering', 'parser: six names sorted'),
    ('object type', 'local function object(value)\n  if type(value) ~= "table" then return nil end', 'local function object(value)\n  -- accept non-tables', 'parser type guard'),
    ('array type', 'local function array(value)\n  if type(value) ~= "table" then return nil end', 'local function array(value)\n  -- accept non-tables', 'parser type guard'),
    ('name type', 'if type(value) == "string" and value ~= "" then return value end', 'if value ~= nil then return value end', 'text: snapshot filters names'),
    ('date type', 'if not finite(date) then date = -math.huge end', 'if false then date = -math.huge end', 'parser: missing dates sort last'),
    ('file version', 'if not raw or raw.version ~= 1 then return nil end', 'if not raw then return nil end', 'text: snapshot rejects another version'),
    ('JSON controls', 'return string.format("\\\\u%04x", string.byte(char))', 'return char', 'text: quote backslash UTF-8 and controls'),
    ('duplicate names', 'if label and not seen[label] then', 'if label then', 'parser: duplicate name once'),
    ('duplicate look order', 'table.sort(identifiers)', 'table.sort(identifiers, function(a, b) return a > b end)', 'parser: duplicate uses first identifier look'),
    ('latest assertion', 'date > timestamp', 'date < timestamp', 'parser: latest numeric start wins'),
    ('areas exclusion', 'local fields = { \'"version":1\'', 'local fields = { \'"areas":[]\', \'"version":1\'', 'text: exact bytes with looks'),
    ('same-folder temp', 'local temp = folder .. "/.focus-"', 'local temp = "/wrong/.focus-"', 'atomic: temp in same folder'),
    ('rename', 'assert(fs.rename(temp, path))', '-- no rename', 'atomic: rename to final file'),
    ('focus error boundary', 'focus_safe(M.focus_start)', 'M.focus_start()', 'fault stays inside start'),
]
for field in ('focus_source_watch', 'focus_source_timer', 'focus_initial_timer', 'focus_retry_timer', 'focus_export_watch', 'focus_gate_timer'):
    guards.append(('stop ' + field, '"' + field + '"', '"unused_' + field + '"', 'stop stops/clears resources'))

with tempfile.TemporaryDirectory(prefix='ar-focus-guards-') as temp:
    for index, (label, before, after, expected) in enumerate(guards):
        count = source.count(before)
        if count != 1:
            raise SystemExit(f'FAIL guard {label}: expected one source match, got {count}')
        path = Path(temp) / f'{index}.lua'
        path.write_text(source.replace(before, after, 1))
        result = subprocess.run(['bash', 'tests/hammerspoon.test.sh'], env={**os.environ, 'HAMMERSPOON_SOURCE': str(path)}, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if result.returncode == 0:
            raise SystemExit(f'FAIL guard survived: {label}: {before!r} -> {after!r}')
        lines = result.stdout.splitlines()
        failure = next((line for line in lines if 'FAIL ' in line),
                       next((line for line in lines if not line.startswith('ok ')), '(no output)'))
        print(f'ok guard {label}: {before!r} -> {after!r}; failed: {failure}')
    path = Path(temp) / 'luau-only.lua'
    path.write_text('local x = 0; x += 1\n' + source)
    result = subprocess.run(['bash', 'tests/hammerspoon_lua54.test.sh'], env={**os.environ, 'HAMMERSPOON_SOURCE': str(path)}, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if result.returncode == 0 or "syntax error near '+'" not in result.stdout:
        raise SystemExit('FAIL Lua 5.4 guard did not reject +=: ' + result.stdout)
    print("ok guard Lua 5.4 syntax: prepend 'local x = 0; x += 1'; failed: syntax error near '+'")
PY
