#!/bin/bash
# Execute the real roster and its real modules with an isolated in-memory Tern.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
copy=$(mktemp -d /tmp/focus-roster-test.XXXXXX)
trap 'rm -rf "$copy"' EXIT
mkdir -p "$copy/lib" "$copy/tests/helpers" "$copy/tests/samples" "$copy/prototype/layer-cards"
cp tests/helpers/*.luau "$copy/tests/helpers/"
cp tests/samples/*.luau "$copy/tests/samples/"
# PROTOTYPE (layer cards): the prototype's modules, which lib/ requires.
for file in lib/*.luau prototype/layer-cards/*.luau simul.luau cache.luau roster.luau; do
  case "$file" in lib/*) runtime='../tests/helpers/focus_runtime';; prototype/*) runtime='../../tests/helpers/focus_runtime';; *) runtime='./tests/helpers/focus_runtime';; esac
  { printf 'setfenv(1, setmetatable({tern = require("%s").tern}, {__index = getfenv()}))\n' "$runtime"; cat "$file"; } > "$copy/$file"
done
cat >> "$copy/roster.luau" <<'LUA'
return {init=new_roster,adopt=adopt,ctx=ctx_of,refilter=refilter,perform=perform,orders=lane_orders,flush=flush_outbox,frame=queue_frame,focus=on_focus,resumes=advance_resumes,select=select_pane,card=card_path,send=do_send,answer=send_answer,submit=form_submit,sync=sync_settings,commit_map=commit_map,absorb=absorb}
LUA
printf 'require("./tests/helpers/focus_roster_cases").run(require("./roster"))\n' > "$copy/run.luau"
(cd "$copy" && luau run.luau)
