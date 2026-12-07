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
        '.ar-mv-check .ar-btn:first-child:check') next=loading ;;
        '.is-move-folder .ar-sheet-f .ar-btn:first-child:preview') next=reopen ;;
        '.ar-mv-check .ar-btn:first-child:reopen') next=second-preview ;;
        '.is-move-folder .ar-sheet-f .is-primary:second-preview') next=waiting ;;
        *) exit 1 ;;
    esac
    echo "$next" >"$SIMUL_MOVE_SHOT_STEP"
    ;;
ctl)
    case $2 in
    state) printf '{"viewport":[1280,860],"theme":"%s"}\n' "$(cat "$SIMUL_MOVE_SHOT_STEP.theme" 2>/dev/null || echo dark)" ;;
    tree)
        count=0
        case "$3:$step" in
        '.sph-bar:tour'|'.sph-tour-card:tour'|'.sph-board:browse'|'.ar-mv-bulb:browse'|'.ar-mv-check:check') count=1 ;;
        '.is-move-folder .ar-sheet-f .is-off:loading') count=1 ;;
        '.is-move-folder .ar-sheet-f .is-primary:not(.is-off):preview'|'.is-move-folder .ar-sheet-f .is-primary:not(.is-off):second-preview') count=1 ;;
        '.ar-mv-check:after') count=4 ;;
        esac
        y=100
        if [ "$3" = .sph-bar ]; then y=760; fi
        printf '{"count":%s,"nodes":[{"rect":[100,%s,100,100]}]}\n' "$count" "$y"
        ;;
    esac
    ;;
shot)
    # shots.sh reads each capture to mask the account picture: write a real PNG.
    magick -size 640x480 xc:'#202020' "$2"
    case "$2:$step" in
        *-loading.png:loading) echo preview >"$SIMUL_MOVE_SHOT_STEP" ;;
        *-waiting.png:waiting) echo after >"$SIMUL_MOVE_SHOT_STEP" ;;
    esac
    ;;
theme) echo "$2" >"$SIMUL_MOVE_SHOT_STEP.theme" ;;
stop|log|key|size) ;;
*) exit 1 ;;
esac
BASH
chmod +x "$driver"
printf '#!/bin/sh\n[ -f "$1/plugin.toml" ]\n' >"$HOME/@dev/tern-plugins/tools/css-strip"
mkdir -p "$HOME/.local/bin"
printf '#!/bin/sh\n[ "$1 $2" = "plugin link" ] && [ -f "$3/plugin.toml" ]\n' >"$HOME/.local/bin/tern"
chmod +x "$HOME/@dev/tern-plugins/tools/css-strip" "$HOME/.local/bin/tern"
bash tools/shots.sh moves >"$scratch/driver.log" 2>&1 || { cat "$scratch/driver.log"; exit 1; }
for state in check loading preview waiting after; do
    test -f "$SIMUL_MOVE_SHOTS/wide-dark-$state.png"
done
printf 'ok move shots: capture the atlas check, loading, preview, wait and result\n'
