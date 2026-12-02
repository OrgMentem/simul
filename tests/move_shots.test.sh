#!/bin/bash
# A fixture driver exercises the moves capture sequence, including the tour.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d /tmp/simul-move-shots-test.XXXXXX)
trap 'rm -rf "$scratch"' EXIT
export HOME=$scratch/home
export SIMUL_MOVE_SHOTS=$scratch/shots SIMUL_SPHERES_SIZE=wide-dark
export SIMUL_MOVE_SHOT_STEP=$scratch/step
mkdir -p "$HOME/@dev/tern-plugins/tools"
driver=$HOME/@dev/tern-plugins/tools/tern-sandbox
cat >"$driver" <<'BASH'
#!/bin/bash
set -euo pipefail
[ "$1" = --plugin ]
shift 3
step=$(cat "$SIMUL_MOVE_SHOT_STEP" 2>/dev/null || true)
case $1 in
start) echo start >"$SIMUL_MOVE_SHOT_STEP" ;;
click)
    case "$2:$step" in
        '[title="Agents"]:start') next=start ;;
        '.sph-toggle:start') next=tour ;;
        '.sph-tour-card .ar-tour-top button:tour') next=browse ;;
        '.ar-mv-bulb:browse') next=check ;;
        '.ar-mv-check .ar-btn:first-child:check') next=preview ;;
        '.is-move-folder .ar-sheet-f .is-primary:preview') next=waiting ;;
        '.ar-mv-check .ar-btn:waiting') next=after ;;
        *) exit 1 ;;
    esac
    echo "$next" >"$SIMUL_MOVE_SHOT_STEP"
    ;;
ctl)
    case $2 in
    state) echo '{"viewport":[1280,860]}' ;;
    tree)
        count=0
        case "$3:$step" in
        '.sph-bar:tour'|'.sph-tour-card:tour'|'.sph-board:browse'|'.ar-mv-bulb:browse'|'.ar-mv-check:check'|'.ar-mv-body:preview') count=1 ;;
        '.ar-mv-check:after') count=3 ;;
        esac
        y=100
        if [ "$3" = .sph-bar ]; then y=760; fi
        printf '{"count":%s,"nodes":[{"rect":[100,%s,100,100]}]}\n' "$count" "$y"
        ;;
    esac
    ;;
shot) touch "$2" ;;
stop|log|key|size|theme) ;;
*) exit 1 ;;
esac
BASH
chmod +x "$driver"
bash tools/shots.sh moves >"$scratch/driver.log" 2>&1 || { cat "$scratch/driver.log"; exit 1; }
for state in check preview waiting after; do
    test -f "$SIMUL_MOVE_SHOTS/wide-dark-$state.png"
done
printf 'ok move shots: dismiss the sphere tour before the bulb and capture all four states\n'
