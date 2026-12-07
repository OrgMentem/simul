#!/bin/bash
# Runs one cases module against the real roster and its real modules, with an
# isolated in-memory Tern (tests/helpers/focus_runtime.luau).
#
#   bash tests/helpers/roster_harness.sh CASES   (tests/helpers/CASES.luau, with `run(R)`)
set -euo pipefail
cases=$1
cd "$(dirname "$0")/../.."
copy=$(mktemp -d /tmp/roster-harness.XXXXXX)
trap 'rm -rf "$copy"' EXIT
mkdir -p "$copy/lib" "$copy/tests/helpers" "$copy/tests/samples"
cp tests/helpers/*.luau "$copy/tests/helpers/"
cp tests/samples/*.luau "$copy/tests/samples/"
for file in lib/*.luau roster.luau; do
  case "$file" in lib/*) runtime='../tests/helpers/focus_runtime';; *) runtime='./tests/helpers/focus_runtime';; esac
  { printf 'setfenv(1, setmetatable({tern = require("%s").tern}, {__index = getfenv()}))\n' "$runtime"; cat "$file"; } > "$copy/$file"
done
cat >> "$copy/roster.luau" <<'LUA'
return {init=new_roster,adopt=adopt,look=look,tick=tick,ctx=ctx_of,refilter=refilter,perform=perform,orders=lane_orders,flush=flush_outbox,frame=queue_frame,focus=on_focus,resumes=advance_resumes,select=select_pane,card=card_path,send=do_send,stopped=send_stopped,answer=send_answer,submit=form_submit,sync=sync_settings,commit_map=commit_map,absorb=absorb,full=ensure_full,detail=build_detail,render=render_main,adopt_outbox=adopt_outbox}
LUA
cat > "$copy/run.luau" <<LUA
local H = require("./tests/helpers/focus_runtime")
local Presence = require("./lib/spheres_presence")
local original_open = H.cx.open
function H.cx:open(url, opts)
    local token = string.match(url, "^tern%-simul://spheres%-ready/(.+)$")
    if not token then original_open(self, url, opts); return end
    local types = H.sphere_types or { { kind = require("./lib/spheres_view_kind") } }
    Presence.event(H.tern, self, { ev = "action", act = "spheres-ready", value = token .. "|" .. Presence.status(types) })
end
require("./tests/helpers/$cases").run(require("./roster"))
LUA
(cd "$copy" && luau run.luau)
