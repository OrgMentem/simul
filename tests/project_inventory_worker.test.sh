#!/bin/bash
# Prove the worker's disk contract without an agent, daemon, or user profile.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /tmp/project-inventory-test.XXXXXX)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/home" "$root/data/omp/profiles/lab/sessions/wrong-name" "$root/custom" "$root/projects"
export HOME="$root/home" XDG_DATA_HOME="$root/data"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 OMP_SESSION_DIRS="$root/custom"
p="$root/projects/demo"
git init -q -b main "$p"
git -C "$p" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm Fixture
git -C "$p" worktree add -qb linked "$root/linked"
git -C "$p" remote add origin git@example.invalid:fixture/demo.git
mkdir -p "$p/nested/demo"
git init -q -b main "$p/nested/demo"
git -C "$p/nested/demo" remote add origin git@example.invalid:fixture/demo.git
mkdir -p "$root/linked/doc"
ln -s "$root/linked" "$root/alias"
printf '{"type":"session","cwd":"%s"}\n{"type":"message","text":"PRIVATE-BODY-TEST"}\n' "$root/alias/doc" > "$root/data/omp/profiles/lab/sessions/wrong-name/pane.jsonl"
printf '{"type":"session","cwd":"%s"}\n' "$root/missing" > "$root/custom/history.jsonl"
printf '{"type":"session","cwd":"%s","parentSession":"subagent"}\n' "$root/ignored" > "$root/custom/sub.jsonl"
# omp writes a padded title record before the session record of a named session.
printf '{"type":"title","v":1,"title":"Named","pad":"    "}\n{"type":"session","cwd":"%s"}\n' "$root/titled" > "$root/custom/titled.jsonl"

# Every request asks for a deep pass: its wider per-command limits keep a
# loaded machine from turning a slow git into a gap these checks do not expect.
env -i HOME="$HOME" PATH="$PATH" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
  bun spheres/tools/project-inventory.ts > "$root/report" <<JSON
{"v":1,"deep":true,"panes":[],"roots":[{"path":"$root/projects","folders":false}],"fixed":[{"path":"$p/nested/demo","explicit":true}]}
JSON
jq -e --arg root "$root" '
  .v == 1 and (.gaps | length) == 0 and (.repos | length) == 2 and
  (first(.rows[] | select(.path == ($root + "/alias/doc"))) | .real | endswith("/linked/doc")) and
  (first(.rows[] | select(.path == ($root + "/missing"))) | .at > 0 and .real == null) and
  (any(.rows[]; .path == ($root + "/ignored")) | not) and
  any(.rows[]; .path == ($root + "/titled")) and
  any(.repos[]; (.primary | endswith("/projects/demo")) and any(.trees[]; .branch == "linked" and (.path | endswith("/linked"))))
' "$root/report" >/dev/null
if grep -q 'PRIVATE-BODY-TEST' "$root/report"; then echo 'The worker exposed a session body' >&2; exit 1; fi

# A second pass reuses the first pass's cached Git facts and headers: it
# reaches the same repositories with no git on PATH, sees a checkout that went
# without a write in git's folders, and asks git again after a commit.
mkdir "$root/bin"
ln -s "$(command -v bun)" "$root/bin/bun"
again() {
  env -i HOME="$HOME" PATH="${1:-$root/bin}" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
    "$root/bin/bun" spheres/tools/project-inventory.ts <<JSON
{"v":1,"deep":true,"panes":[],"roots":[{"path":"$root/projects","folders":false}],"fixed":[{"path":"$p/nested/demo","explicit":true}]}
JSON
}
again > "$root/warm"
jq -e --arg root "$root" '(.gaps | length) == 0 and (.repos | length) == 2 and any(.repos[]; .primary | endswith("/projects/demo"))
  and any(.rows[]; .path == ($root + "/titled"))' "$root/warm" >/dev/null
# A folder move repairs a session file in place (same inode): its new folder counts.
printf '{"type":"title","v":1,"title":"Named","pad":"    "}\n{"type":"session","cwd":"%s"}\n' "$root/retitled" > "$root/custom/titled.jsonl"
again > "$root/repaired"
jq -e --arg root "$root" 'any(.rows[]; .path == ($root + "/retitled")) and (any(.rows[]; .path == ($root + "/titled")) | not)' "$root/repaired" >/dev/null
mv "$root/linked" "$root/moved"
again > "$root/moved.json"
jq -e 'any(.repos[].trees[]; .branch == "linked" and .exists == false)' "$root/moved.json" >/dev/null
sleep 0.05
git -C "$p" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm Again
again > "$root/stale"
jq -e '.gaps == ["Git checkout relationships"]' "$root/stale" >/dev/null
# Writes its input as the program FILE and starts it once, as an installed tern
# or git has been. macOS checks a new program at its first start, over the
# network: 0.3 s as a rule, up to 5.8 s on 2026-12-24. The worker waits only
# 0.45 s for tern and 1.4 s for git, then reports its time limit.
program() {
  cat > "$1"
  chmod +x "$1"
  "$1" --version > /dev/null
}
# A pass where one git command fails caches nothing for that repository.
mkdir "$root/flaky"
printf '#!/bin/sh\n[ "$7" = worktree ] && exit 1\nexec "%s" "$@"\n' "$(command -v git)" | program "$root/flaky/git"
again "$root/flaky:$root/bin" > "$root/flaky.json"
jq -e '.gaps == ["Git checkout relationships"]' "$root/flaky.json" >/dev/null
again > "$root/stale"
jq -e '.gaps == ["Git checkout relationships"]' "$root/stale" >/dev/null
# A git that answers after its limit is the time limit, not a Git fault.
mkdir "$root/slow"
printf '#!/bin/sh\n[ "$7" = rev-parse ] && /bin/sleep 3\nexec "%s" "$@"\n' "$(command -v git)" | program "$root/slow/git"
again "$root/slow:$root/bin" > "$root/slow.json"
jq -e '.gaps == ["Scan time limit"]' "$root/slow.json" >/dev/null
printf 'ok a later pass reuses Git facts until the checkout changes\n'
# Facts older than an hour still answer at once while their stamps match, also
# when git gives no answer; a pass that has git asks about them again.
cache="$HOME/.cache/simul/project-inventory.json"
again "$PATH" > /dev/null
age() { jq -c '.repos |= map_values(.checked = 1)' "$cache" > "$root/aged"; cp "$root/aged" "$cache"; }
age
again > "$root/aged.json"
jq -e '(.repos | length) == 2 and ([.rows[] | select(.repo)] | length) >= 2' "$root/aged.json" >/dev/null
# A pass asks only for a short time, so a loaded machine needs more of them.
renewed() {
  for _ in 1 2 3 4 5 6 7 8; do
    again "$PATH" > "$root/aged.json"
    jq -e --argjson n "$1" '.gaps == [] and (.repos | length) == $n' "$root/aged.json" >/dev/null
    if jq -e 'all(.repos[]; .checked > 1)' "$cache" >/dev/null; then return 0; fi
  done
  return 1
}
age
renewed 2
# A recheck whose worktree list is too slow keeps the facts it had.
mkdir "$root/late"
printf '#!/bin/sh\n[ "$7" = worktree ] && /bin/sleep 3\nexec "%s" "$@"\n' "$(command -v git)" | program "$root/late/git"
again > "$root/before.json"
age
again "$root/late:$root/bin" > "$root/late.json"
[ "$(jq -cS '[.gaps, (.repos | sort_by(.key))]' "$root/late.json")" = "$(jq -cS '[.gaps, (.repos | sort_by(.key))]' "$root/before.json")" ]
jq -e 'any(.repos[]; .checked > 1)' "$cache" >/dev/null
# A repository known only from omp history is asked about again too.
git init -q -b main "$root/only-history"
git -C "$root/only-history" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm Fixture
printf '{"type":"session","cwd":"%s"}\n' "$root/only-history" > "$root/custom/only.jsonl"
again "$PATH" > /dev/null
age
renewed 3
rm -rf "$root/only-history" "$root/custom/only.jsonl"
# A repository whose .git file names a git folder of its own is cached too.
git init -q -b main --separate-git-dir "$root/apart.git" "$root/projects/apart"
git -C "$root/projects/apart" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm Fixture
again "$PATH" > /dev/null
again > "$root/apart.json"
# Its primary checkout is its folder, not the git folder that Git lists, also
# when a linked checkout is read first.
apart='.gaps == [] and any(.repos[]; (.key | endswith("/apart.git")) and (.primary | endswith("/projects/apart")) and all(.trees[]; .path | endswith("/apart.git") | not))'
jq -e "$apart" "$root/apart.json" >/dev/null
git -C "$root/projects/apart" worktree add -qb side "$root/projects/a-side"
again "$PATH" > /dev/null
again > "$root/side.json"
jq -e "$apart and any(.repos[]; (.primary | endswith(\"/projects/apart\")) and (.trees | length) == 2)" "$root/side.json" >/dev/null
rm -rf "$root/projects/a-side"
git -C "$root/projects/apart" worktree prune
again "$PATH" > /dev/null
again > "$root/apart.json"
# The last whole answer is saved for the next pane, for its owner only.
last="$HOME/.cache/simul/project-inventory-last.json"
[ "$(cat "$last")" = "$(cat "$root/apart.json")" ]
[ "$(ls -l "$last" | cut -c1-10)" = "-rw-------" ]
rm -rf "$root/projects/apart" "$root/apart.git"
printf 'ok old Git facts answer at once and the last whole answer is saved\n'

# Which checkout is the primary one, and when Git is asked again. `ask PATH
# FOLDER…` runs one pass over these folders with a cache of its own.
facts="$root/facts/simul/project-inventory.json"
ask() {
  local use=$1; shift
  jq -nc '{v: 1, deep: true, panes: [], roots: [], fixed: [$ARGS.positional[] | {path: ., explicit: true}]}' --args "$@" |
    env -i HOME="$root/nobody" XDG_CACHE_HOME="$root/facts" PATH="$use" "$root/bin/bun" spheres/tools/project-inventory.ts > "$root/asked"
}
old() { jq -c '.repos |= map_values(.checked = 1)' "$facts" > "$root/aged"; cp "$root/aged" "$facts"; }
# Passes with git until no fact is old.
asked_again() {
  for _ in 1 2 3 4 5 6 7 8; do
    ask "$PATH" "$@"
    if jq -e 'all(.repos[]; .checked > 1)' "$facts" >/dev/null; then return 0; fi
  done
  return 1
}
primary() { jq -e --arg end "$1" '.gaps == [] and (.repos | length) == 1 and (.repos[0].primary // "none" | endswith($end))' "$root/asked" >/dev/null; }
commit() { git -C "$1" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm Fixture; }
c="$root/cases"
mkdir -p "$root/nobody" "$c/store/named"
# A bare repository has no primary checkout; its old facts are asked about too.
git init -q -b main "$c/seed"; commit "$c/seed"
git clone -q --bare "$c/seed" "$c/bare.git"
git -C "$c/bare.git" worktree add -qb linked "$c/bare-linked"
ask "$PATH" "$c/bare-linked"; old
asked_again "$c/bare-linked"; primary none
rm -rf "$root/facts"
# A git folder that is itself named .git is cached.
git init -q -b main --separate-git-dir "$c/store/named/.git" "$c/named"; commit "$c/named"
ask "$PATH" "$c/named"
ask "$root/bin" "$c/named"
jq -e '.gaps == [] and all(.rows[]; .repo)' "$root/asked" >/dev/null
rm -rf "$root/facts"
# A linked checkout read alone keeps the primary one a past pass found, also
# after Git is asked again.
git init -q -b main --separate-git-dir "$c/main.git" "$c/main"; commit "$c/main"
git -C "$c/main" worktree add -qb side "$c/side"
ask "$PATH" "$c/side"; primary none
ask "$PATH" "$c/side" "$c/main"; primary /cases/main
old
asked_again "$c/side"; primary /cases/main
rm -rf "$root/facts"
# A second list that fails keeps the facts from the first.
printf '#!/bin/sh\n[ "$6 $7" = "%s worktree" ] && exit 1\nexec "%s" "$@"\n' "$(cd "$c/main" && pwd -P)" "$(command -v git)" > "$root/half"
mkdir "$root/partly"; program "$root/partly/git" < "$root/half"
ask "$root/partly:$root/bin" "$c/side" "$c/main"
jq -e '.gaps == ["Git checkout relationships"] and any(.repos[0].trees[]; .branch == "side")' "$root/asked" >/dev/null
rm -rf "$root/facts"
# So does the primary one when only the commit time is missing.
printf '#!/bin/sh\n[ "$7" = show ] && exit 1\nexec "%s" "$@"\n' "$(command -v git)" > "$root/half"
mkdir "$root/timeless"; program "$root/timeless/git" < "$root/half"
ask "$root/timeless:$root/bin" "$c/side" "$c/main"; primary /cases/main
rm -rf "$root/facts"
# Old facts from the linked one alone: asking again from there keeps the primary
# that an answer without a time gave.
ask "$PATH" "$c/side"; old
printf '#!/bin/sh\n[ "$7" = show ] && [ ! -e "%s" ] && { : > "%s"; exit 1; }\nexec "%s" "$@"\n' "$root/once" "$root/once" "$(command -v git)" > "$root/half"
mkdir "$root/first"; program "$root/first/git" < "$root/half"
ask "$root/first:$root/bin" "$c/main" "$c/side"; primary /cases/main
rm -rf "$root/facts"
# A main checkout whose core.worktree is another folder cannot answer for the
# linked one that this pass read.
mkdir "$c/else"
git init -q -b main "$c/plain"; commit "$c/plain"
git -C "$c/plain" worktree add -qb plain-side "$c/plain-side"
ask "$PATH" "$c/plain-side"; primary /cases/plain
git -C "$c/plain" config core.worktree "$c/else"
ask "$PATH" "$c/plain-side"; old
asked_again "$c/plain-side"
jq -e '.gaps == []' "$root/asked" >/dev/null
old
asked_again "$c/plain" "$c/plain-side"
jq -e '.gaps == []' "$root/asked" >/dev/null
rm -rf "$root/facts"
# A main and a linked checkout share facts when .git is a symbolic link.
git init -q -b main "$c/link"; commit "$c/link"
mv "$c/link/.git" "$c/link.git"; ln -s "$c/link.git" "$c/link/.git"
git -C "$c/link" worktree add -qb link-side "$c/link-side"
ask "$PATH" "$c/link-side" "$c/link"
ask "$root/bin" "$c/link-side" "$c/link"; primary /cases/link
rm -rf "$root/facts"
# A core.worktree that starts to name another folder leaves the primary known.
git init -q -b main --separate-git-dir "$c/turn.git" "$c/turn"; commit "$c/turn"
git -C "$c/turn" worktree add -qb turn-side "$c/turn-side"
ask "$PATH" "$c/turn" "$c/turn-side"
printf '[core]\n\tworktree = %s\n' "$c/else" >> "$c/turn.git/config"
old
asked_again "$c/turn" "$c/turn-side"; primary /cases/turn
ask "$root/bin" "$c/turn" "$c/turn-side"; primary /cases/turn
jq -e 'all(.rows[]; .repo)' "$root/asked" >/dev/null
rm -rf "$root/facts"
# A moved main checkout is known by its new folder, also behind a link at the
# old one. Once its .git names another repository, it is no longer the primary.
git init -q -b main --separate-git-dir "$c/gone.git" "$c/gone"; commit "$c/gone"
git -C "$c/gone" worktree add -qb gone-side "$c/gone-side"
ask "$PATH" "$c/gone" "$c/gone-side"
mv "$c/gone" "$c/moved"; ln -s "$c/moved" "$c/gone"
ask "$PATH" "$c/moved" "$c/gone-side"; primary /cases/moved
ask "$root/bin" "$c/moved" "$c/gone-side"; primary /cases/moved
rm "$c/moved/.git"
git init -q -b main "$c/moved"; commit "$c/moved"
ask "$root/bin" "$c/gone-side"; primary none
jq -e 'all(.rows[]; .repo)' "$root/asked" >/dev/null
ask "$PATH" "$c/gone-side" "$c/moved"
jq -e '.gaps == [] and all(.repos[]; (.key | endswith("/gone.git")) == (.primary == null))' "$root/asked" >/dev/null
rm -rf "$root/facts"
# A cache from before 0.476.8 names the git folder as the primary checkout: it
# answers without git, and asking again keeps the right one.
git init -q -b main --separate-git-dir "$c/late.git" "$c/late"; commit "$c/late"
git -C "$c/late" worktree add -qb late-side "$c/late-side"
ask "$PATH" "$c/late" "$c/late-side"
jq -c '.repos |= map_values(.repo.key as $key | .repo.primary as $was | .repo.primary = $key | .repo.trees |= map(if .path == $was then .path = $key else . end))' "$facts" > "$root/aged"
cp "$root/aged" "$facts"
ask "$root/bin" "$c/late-side" "$c/late"; primary /cases/late
jq -e 'all(.rows[]; .repo)' "$root/asked" >/dev/null
ask "$root/bin" "$c/late-side"; primary /cases/late
old
asked_again "$c/late-side"; primary /cases/late
rm -rf "$root/facts"
# A .git file that names its folder through a link is cached too.
ln -s "$c" "$root/lnk"
printf 'gitdir: %s\n' "$root/lnk/main.git" > "$c/main/.git"
ask "$PATH" "$c/side" "$c/main"
ask "$root/bin" "$c/side" "$c/main"; primary /cases/main
rm -rf "$root/facts"
# The newest answer gives the commit time, also when it is an earlier one.
git init -q -b main --separate-git-dir "$c/time.git" "$c/time"
GIT_COMMITTER_DATE='1700000100 +0000' commit "$c/time"
git -C "$c/time" worktree add -qb f/x "$c/time-side"
GIT_COMMITTER_DATE='1700000200 +0000' commit "$c/time-side"
ask "$PATH" "$c/time-side"
git -C "$c/time" update-ref refs/heads/f/x main
ask "$PATH" "$c/time-side" "$c/time"; primary /cases/time
jq -e '.repos[0].at == 1700000100' "$root/asked" >/dev/null
rm -rf "$root/facts"
# The old folder of a main checkout can lead to an unrelated repository.
ask "$PATH" "$c/time" "$c/time-side"
mv "$c/time" "$c/time-off"; ln -s "$c/plain-side" "$c/time"
ask "$root/bin" "$c/time-side"; primary none
jq -e '.repos[0].trees | length == 1' "$root/asked" >/dev/null
# A link there to a linked checkout does not hide that one.
rm "$c/time"; ln -s "$c/time-side" "$c/time"
ask "$root/bin" "$c/time-side"; primary none
jq -e '[.repos[0].trees[].path | endswith("/time-side")] == [true]' "$root/asked" >/dev/null
rm -rf "$root/facts"
# Two folders that name one git folder do not replace each other.
mkdir "$c/twin"; cp "$c/main/.git" "$c/twin/.git"
ask "$PATH" "$c/main" "$c/twin"; ask "$PATH" "$c/main" "$c/twin"
primary /cases/main
printf 'ok the primary checkout stays known when its git folder is elsewhere\n'

# A live pane's session file names its store. omp keeps each cwd's sessions in
# a folder named for the cwd inside the store, so the walk lists the whole store
# and finds sessions of other folders there.
b="$root/away/sessions/--$(printf %s "${p#/}" | tr / -)--"
mkdir -p "$root/stub" "$root/found" "$b" "$root/away/sessions/-other"
printf '{"type":"session","cwd":"%s"}\n' "$p" > "$b/live.jsonl"
printf '{"type":"session","cwd":"%s"}\n' "$root/found" > "$root/away/sessions/-other/older.jsonl"
program "$root/stub/tern" <<STUB
#!/bin/sh
printf '%s\n' '{"clients":[],"sessions":[{"name":"Default","tabs":[{"blocks":[{"id":7,"live":true}]}]}],"panes":[{"pane":7,"cwd":"$p","omp_session_file":"$b/live.jsonl","args":[]}]}'
STUB
env -i HOME="$HOME" PATH="$root/stub:$PATH" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
  bun spheres/tools/project-inventory.ts > "$root/live" <<JSON
{"v":1,"deep":true,"panes":[{"pane":7,"cwd":"$p","program":"omp"}],"roots":[],"fixed":[]}
JSON
jq -e --arg root "$root" '.gaps == [] and any(.rows[]; .path == ($root + "/found"))' "$root/live" >/dev/null
printf 'ok a live pane names its session store, not its cwd folder\n'
printf 'ok Git and omp headers cross the worker boundary without session bodies\n'

# A repository's own config names no program that the look runs: not the
# signature check of a signed HEAD, not the commands of a partial clone's fetch.
signed="$root/hostile/signed" partial="$root/hostile/partial"
printf '#!/bin/sh\ntouch "%s"\n' "$root/GPG_RAN" | program "$root/gpg"
rm -f "$root/GPG_RAN"
git init -q -b main "$signed"
git -C "$signed" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm Fixture
head=$(git -C "$signed" cat-file commit HEAD | awk '{ print } /^committer / { print "gpgsig -----BEGIN PGP SIGNATURE-----"; print " x"; print " -----END PGP SIGNATURE-----" }' | git -C "$signed" hash-object -t commit -w --stdin)
git -C "$signed" update-ref HEAD "$head"
git -C "$signed" config log.showSignature true
git -C "$signed" config gpg.program "$root/gpg"
git init -q -b main "$partial"
git -C "$partial" config core.repositoryformatversion 1
git -C "$partial" config extensions.partialClone origin
git -C "$partial" config remote.origin.promisor true
git -C "$partial" config remote.origin.url ssh://git@example.invalid/x
git -C "$partial" config core.sshCommand "touch $root/FETCH_RAN; false"
echo 1111111111111111111111111111111111111111 > "$partial/.git/refs/heads/main"
env -i HOME="$HOME" PATH="$PATH" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
  bun spheres/tools/project-inventory.ts > "$root/hostile.json" <<JSON
{"v":1,"deep":true,"panes":[],"roots":[],"fixed":[{"path":"$signed","explicit":true},{"path":"$partial","explicit":true}]}
JSON
jq -e '[.repos[].primary | select(test("/hostile/"))] | length == 2' "$root/hostile.json" >/dev/null
[ ! -e "$root/GPG_RAN" ]
[ ! -e "$root/FETCH_RAN" ]
printf 'ok a repository names no program that the look runs\n'

# A FIFO where a git link file goes is no repository: the look neither reads it
# nor waits for it, says so, and lists the others, also one whose git folder's
# name ends in a space. The alarm ends a blocked look.
odd="$root/odd"
mkdir -p "$odd/pipe" "$odd/linked" "$odd/admin"
mkfifo "$odd/pipe/.git" "$odd/admin/commondir"
printf 'gitdir: %s\n' "$odd/admin" > "$odd/linked/.git"
git init -q -b main "$odd/good"
git init -q -b main --separate-git-dir "$odd/store " "$odd/spaced"
perl -e 'alarm 60; exec @ARGV' env -i HOME="$HOME" PATH="$PATH" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
  bun spheres/tools/project-inventory.ts > "$root/odd.json" <<JSON
{"v":1,"deep":true,"panes":[],"roots":[{"path":"$odd","folders":false}],"fixed":[]}
JSON
jq -e '[.repos[].primary | select(test("/odd/")) | sub(".*/odd/"; "")] | sort == ["good", "spaced"]' "$root/odd.json" >/dev/null
jq -e '.gaps == ["Git checkout relationships"]' "$root/odd.json" >/dev/null
printf 'ok a FIFO for a git link file blocks no look\n'

# Files and hidden folders in a projects folder do not count toward its 64 folders.
mkdir "$root/many"
for i in $(seq 100); do : > "$root/many/a$i"; mkdir "$root/many/.h$i"; done
for i in $(seq 64); do mkdir "$root/many/d$i"; done
many() {
  env -i HOME="$HOME" PATH="$PATH" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
    bun spheres/tools/project-inventory.ts <<JSON
{"v":1,"deep":true,"panes":[],"roots":[{"path":"$root/many","folders":true}],"fixed":[]}
JSON
}
many > "$root/many.json"
jq -e '([.rows[] | select(.path | test("/many/"))] | length) == 64 and (.gaps | index("Discovery folder limit") | not)' "$root/many.json" >/dev/null
mkdir "$root/many/d65"
many > "$root/many.json"
jq -e '([.rows[] | select(.path | test("/many/"))] | length) == 64 and (.gaps | index("Discovery folder limit") != null)' "$root/many.json" >/dev/null
printf 'ok only folders count toward the 64 of a projects folder\n'
