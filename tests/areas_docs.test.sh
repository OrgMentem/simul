#!/bin/bash
# Current public names, independent of release-note history and git depth.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
from pathlib import Path
readme = Path('README.md').read_text()
current = readme.split('## Changes in ', 1)[0]
for new, old in [
 ('every area’s projects folder (settings › Areas)', 'every base (settings › Bases)'),
 ('show areas (experimental)', 'Experimental: focus'),
 ('open the areas panel', 'open the lens panel'),
 ('## Shown areas and Focus', '## Domain focus'),
 ('### Area controls decisions', '### Focus controls decisions'),
 ('### First use without an areas file or focus file', '### First use without focus files'),
 ('### Shown areas in a roster', '### Roster focus decisions'),
 ('### Area visibility decisions', '### Focus reach decisions'),
 ('### Areas and Focus structure decisions', '### Focus structure decisions'),
 ('agent-areas/areas.json', 'agent-domains/domains.json'),
 ('agent-areas/focus.json', 'agent-domains/focus.json'),
 ('`areas: [names]`', '`domains: [names]`'),
 ('`"projects_folder": false`', '`"base": false`'),
 ('agent-areas which --json', 'agent-domains which --json'),
]:
 assert new in current, new
 assert old not in current, old
 print('ok docs: ' + new)
design = Path('DESIGN.md').read_text()
for new, old in [('Areas and Focus', 'Focus grammar'), ('show areas (experimental)', 'Experimental: focus'),
 ('active card or open sheet', 'current focus'), ('area’s projects folder', 'chosen base'),
 ('agent-areas areas file', 'agent-domains registry'), ('The Areas settings tab matches General, Replies and Focus.', 'settings › Bases')]:
 assert new in design, new
 assert old not in design, old
 print('ok design: ' + new)
product = Path('PRODUCT.md').read_text()
assert 'every area’s projects folder' in product and 'An area is a name for a set of folders' in product
assert 'agent-domains registry' not in product and 'settings › Bases' not in product
print('ok product: shared areas and projects folders')
PY
