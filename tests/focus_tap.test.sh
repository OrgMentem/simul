#!/bin/bash
# Render a real cell, dispatch its action, and run the requested §5 writer.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d /tmp/focus-tap.XXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/config/agent-areas" "$work/lib" "$work/tests/helpers"
cp lib/*.luau "$work/lib/"
cp cache.luau "$work/"
cp tests/helpers/fake_ui.luau "$work/tests/helpers/"
reg=$work/config/agent-areas/areas.json
cat > "$reg" <<'JSON'
{"version":1,"owner":"tools","areas":[{"name":"dev","paths":["~/dev"],"allow":["g"],"deny":["l"],"projects_folder":false,"from":"pattern","unknown":{"x":2}},{"name":"pim","paths":["~/pim"],"modes":["Personal"]}],"restricted":{"g":{}},"deny":{"l":{}},"editors":{"agent-radar":{"seeded":1}},"unknown_top":[2,1]}
JSON
cp "$reg" "$work/original.json"
cat > "$work/tap.luau" <<'LUA'
local F = require("./lib/focus_ui")
local B = require("./lib/bases")
local U = require("./lib/ui")
local Fake = require("./tests/helpers/fake_ui")
local data = require("./data")
U.use(Fake.ui)
local files = {[data.path]=data.text}
local ran = false
B.use({getenv=function(k) return ({HOME="/Users/fixture",XDG_CONFIG_HOME=data.config,AGENT_RADAR_FIXTURE="1"})[k] end,
 now=function() return 1 end,plugin_dir=data.root,
 fs={exists=function(p) return files[p]~=nil end,read=function(p) return files[p] end,write=function(p,t) files[p]=t end,mkdir=function() end,remove=function(p) files[p]=nil end},
 run=function(argv,opts,_cb)
  assert(argv[2]==data.root.."/tools/domains-write.sh" and argv[3]==data.path and argv[6]=="present")
  assert(opts.stdin==data.text)
  ran=true
  print(files[argv[5]])
 end})
local ctx={ui={sheet={kind="settings",page=4}},settings={domain_focus=true},list={focus={known={"Work"},known_present=true}}}
local tree=U.div("root",F.settings_page(ctx))
local cell=Fake.by_class(tree,"ar-fmap-cell")[1]
if data.hand then
 assert(Fake.act(cell)==nil)
 F.act(ctx,"focus-map","dev|Work")
 assert(not ran,"hand must not start a writer")
 print("readonly")
else
 local action=assert(Fake.act(cell))
 local act,value=string.match(action,"^([^=]+)=(.*)$")
 assert(value=="dev|Work")
 assert(F.act(ctx,act,value) and ran,"tap must request writer")
end
LUA
prepare() {
  python3 - "$reg" "$work" "$root" "$1" <<'PY'
import pathlib,sys
reg,work,root,hand=sys.argv[1:]
# JSON bytes enter Luau as a long string; fixture paths contain no delimiters.
text=pathlib.Path(reg).read_text()
pathlib.Path(work,'data.luau').write_text('return {path=[=['+reg+']=],config=[=['+work+'/config]=],root=[=['+root+']=],text=[=['+text+']=],hand='+hand+'}\n')
PY
  (cd "$work" && luau tap.luau)
}
for action in add remove; do
  cp "$reg" "$work/expected"
  prepare false > "$work/next"
  bash tools/domains-write.sh "$reg" "$reg.lock" "$work/next" present < "$work/expected"
  python3 - "$reg" "$work/original.json" "$action" <<'PY'
import json,sys
from collections import OrderedDict
path,original,action=sys.argv[1:]
a=json.load(open(path),object_pairs_hook=OrderedDict)
b=json.load(open(original),object_pairs_hook=OrderedDict)
if action=='add': assert a['domains'][0].pop('modes')==['Work']
else: assert 'modes' not in a['domains'][0]
assert a==b, 'tap must preserve every other key and its order'
assert list(a)==list(b) and list(a['domains'][0])==list(b['domains'][0])
print('ok real matrix tap '+action)
PY
done
python3 - "$reg" <<'PY'
import json,sys
p=sys.argv[1];x=json.load(open(p));x['owner']='hand';open(p,'w').write(json.dumps(x,indent=2)+'\n')
PY
cp "$reg" "$work/hand-before"
test "$(prepare true)" = readonly
cmp "$reg" "$work/hand-before"
echo 'ok real matrix tap owner hand writes nothing'
