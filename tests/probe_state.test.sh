#!/bin/bash
# tools/probe.sh state with a fake omp: the empty-folder call runs unless the
# host passes --no-baseline (it holds one from moments before). No real omp runs.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
tmp=$(mktemp -d "${TMPDIR:-/tmp}/simul-probe-state.XXXXXX")
trap '/bin/rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/project"
cat >"$tmp/omp" <<'SH'
#!/bin/sh
if [ "$1" = --version ]; then echo "omp/19.3.0"; exit 0; fi
[ "$*" = '--mode rpc --no-session' ] || exit 1
cat >/dev/null
pwd >>"$PROBE_CALLS"
echo '{"id":"1","type":"response","command":"get_state","success":true,"data":{}}'
SH
chmod +x "$tmp/omp"
export PROBE_CALLS="$tmp/calls"

state() { (cd "$tmp/project" && bash "$root/tools/probe.sh" state "$tmp/omp" "$@"); }
calls() { wc -l <"$PROBE_CALLS" | tr -d ' '; }

out=$(state)
case $out in *"@@ version omp/19.3.0"*"@@ state"*"@@ baseline"*) ;; *) echo "FAIL state: no baseline section: $out"; exit 1 ;; esac
[ "$(calls)" = 2 ] || { echo "FAIL state: $(calls) omp calls, want 2"; exit 1; }
case $(sed -n 2p "$PROBE_CALLS") in */simul-baseline.*) ;; *) echo "FAIL state: the second call ran in $(sed -n 2p "$PROBE_CALLS")"; exit 1 ;; esac
echo "ok   probe state: omp runs in the folder, then in an empty folder"

: >"$PROBE_CALLS"
out=$(state --no-baseline)
case $out in *"@@ baseline"*) echo "FAIL --no-baseline: printed a baseline section"; exit 1 ;; *"@@ version omp/19.3.0"*"@@ state"*) ;; *) echo "FAIL --no-baseline: $out"; exit 1 ;; esac
[ "$(calls)" = 1 ] || { echo "FAIL --no-baseline: $(calls) omp calls, want 1"; exit 1; }
echo "ok   probe state: --no-baseline runs omp in the folder only"
