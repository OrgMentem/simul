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

source = Path('connectors/hammerspoon/simul.lua').read_text()
guards = [
    ('hotkey delete', '    M.hotkey:delete()', '    -- keep the hotkey', 'start again drops the old hotkey'),
    ('kanata stop', '    M.kanata_timer:stop()', '    -- keep the timer', 'stop ends every timer'),
    ('URL unbind', 'hs.urlevent.bind(M.config.url_event, nil)', '-- keep the URL', 'stop unbinds the URL'),
]

with tempfile.TemporaryDirectory(prefix='ar-hs-guards-') as temp:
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
