#!/bin/bash
# The fixture CLIs need only Bun. Opt in to the two real Tern layouts with SIMUL_KIT_SOURCE_SHOTS=1.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d /tmp/simul-kit-shots.XXXXXX)
trap 'rm -rf "$scratch"' EXIT

python3 - "$scratch" <<'PY'
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys

root = Path(sys.argv[1])
home = root / 'home'
home.mkdir()
cli = root / 'src/kit/read-cli.ts'
cli.parent.mkdir(parents=True)


def call(*args, request=None):
    output = subprocess.check_output(['bun', cli, *args], cwd=root, env={'HOME': str(home), 'PATH': os.environ['PATH']},
                                     input=json.dumps(request or {}), text=True)
    return json.loads(output)


shutil.copyfile('tools/kit-source-shot-fixture.ts', cli)
shutil.copyfile('prototype/kit-sources/fixture.json', root / 'kit-source-fixture.json')
scan = call('scan', '--reach', '--json')
listing = call('source', 'list', '-', '--json')
source = next(row for row in listing['sources'] if row['name'] == 'papertrail/agent-skills')
assert any(item['bundle'] == source['bundle'] and item['name'] == 'pr-review' for item in scan['items'])
update = call('source', 'review', '-', '--json', request={'id': source['id']})['draft']['source']
assert update['commit'] == source['pending']['commit'] and update['commit'] != source['commit']
resolved = call('source', 'resolve', '-', '--json', request={'input': 'https://skills.sh/fieldwork/docs-skills/link-check'})
add = call('source', 'add', '-', '--json', request={
    'candidate': resolved['candidate'], 'skills': [resolved['selected']], 'spheres': ['docs']})['draft']['source']
assert [skill['name'] for skill in add['skills']] == ['link-check']
assert any(file['path'] == 'scripts/check-links.py' and file['script'] for file in add['skills'][0]['files'])
install = next(item for item in listing['imports'] if not item.get('problem'))
adopt = call('source', 'adopt', '-', '--json', request={
    'lock': install['lock'], 'name': install['name'], 'spheres': ['docs']})['draft']['source']
assert adopt['original'] == install['path'] and adopt['skills'][0]['name'] == install['name']

# A previous sheet and captures from another size or part are not compose inputs.
out = root / 'comparison'
(out / 'live/wide-dark').mkdir(parents=True)
(out / 'live/wide-dark/kit.png').touch()
(out / 'live/phone-dark').mkdir()
(out / 'live/phone-dark/01-kit-rows.png').touch()
(out / 'phone-dark-pixel-sheet.png').touch()
for script in ('tools/kit-source-shots', 'tools/kit-proactive-shots'):
    command = [sys.executable, script, '--compose-only', '--size', 'phone', '--theme', 'dark']
    env = dict(os.environ, HOME=str(home))
    missing = subprocess.run(command, env=env, capture_output=True, text=True)
    assert missing.returncode and '--out' in missing.stderr, missing
    empty = subprocess.run([*command, '--out', out], env=env, capture_output=True, text=True)
    assert empty.returncode and 'No matching Kit captures' in empty.stderr, empty
assert not (out / 'contact-sheet.png').exists()

proactive = runpy.run_path('tools/kit-proactive-shots')
(root / 'kit-proactive-fixture.json').write_text(json.dumps(proactive['fixture_data'](None, home, 1)))
shutil.copyfile('tools/kit-proactive-shot-fixture.ts', cli)


def learned():
    return [item for item in call('scan', '--reach', '--json')['notices'] if item['kind'] == 'learned-skill']


notice, = learned()
plan = call('plan', '--json', '--view', '-', '--direct=fixture', '--yes', request={
    'op': 'file-in', 'name': notice['skill'], 'learnedSphere': notice['sphere']})
assert plan['phase'] == 'planned' and plan['surprises'] and 'Docs' in plan['lostReach']
assert plan['destination'] == str(home / notice['sphere'] / '.agents')
call('apply', '--json', '--view', plan['id'], plan['effect'], '--yes')
assert not learned()
call('undo', '--json', '--view', plan['id'], '--yes')
assert learned() == [notice]

(root / 'kit-proactive-fixture.json').write_text(json.dumps(proactive['fixture_data'](None, home, 2)))
scan = call('scan', '--reach', '--json')
unused, = [n for n in scan['notices'] if n['kind'] == 'unused-skill']
deny = call('plan', '--json', '--view', '-', '--direct=fixture', '--yes', request=unused['action']['request'])
assert deny['phase'] == 'planned' and deny['surprises']
assert deny['selection'][0]['name'] == unused['skill']
change, = deny['reach']['spheres']
assert change['sphere'] == unused['sphere'] and change['before']['open'] and not change['after']['open']
PY

if [ "${SIMUL_KIT_SOURCE_SHOTS:-0}" != 1 ]; then
    echo 'skipped: set SIMUL_KIT_SOURCE_SHOTS=1 for Kit desktop and phone captures'
    exit 0
fi

if command -v magick >/dev/null; then
    # The old phone sheet is not an image. Only the new wide sheet belongs in the montage.
    magick -size 10x10 xc:white "$scratch/comparison/live/wide-dark/kit.png"
    python3 tools/kit-source-shots --compose-only --out "$scratch/comparison" --reference "$scratch/reference" --theme dark
    test -s "$scratch/comparison/contact-sheet.png"
fi

# Keep both sizes in one sandbox: the phone must act on the open suggestions sheet.
python3 tools/kit-proactive-shots --part 2 --out "$scratch/proactive" --size wide --size phone --theme dark
for size in wide phone; do
    dir=$scratch/proactive/live/$size-dark
    test -s "$dir/04-unused-skill.png"
    test -s "$dir/05-turn-off.png"
    if cmp -s "$dir/04-unused-skill.png" "$dir/05-turn-off.png"; then
        echo "Kit did not show the Deny draft on $size" >&2
        exit 1
    fi
done

python3 tools/kit-source-shots --out "$scratch/shots" --size wide --size phone --theme dark
for size in wide phone; do
    dir=$scratch/shots/live/$size-dark
    for screen in source-detail add-source import; do
        test -s "$dir/$screen.png"
    done
    if cmp -s "$dir/source-detail.png" "$dir/add-source.png" || cmp -s "$dir/add-source.png" "$dir/import.png" ||
        cmp -s "$dir/source-detail.png" "$dir/import.png"; then
        echo "Kit captured the same screen twice on $size" >&2
        exit 1
    fi
done
