# Sourced by the publishing tests: a scratch public repository and a
# maintainer's checkout of it, with invented private lists. No network, no
# private files and no live Tern.
set -euo pipefail
src=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
tmp=$(cd -P "$tmp" && pwd)
trap 'rm -rf "$tmp"' EXIT

git_env=$(git rev-parse --local-env-vars)
while IFS= read -r var; do unset "$var"; done <<<"$git_env"
unset SIMUL_PRIVATE_DIR CSS_STRIP
export HOME=$tmp/home GIT_CONFIG_GLOBAL=$tmp/gitconfig GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=enieuwy GIT_AUTHOR_EMAIL=121954036+enieuwy@users.noreply.github.com
export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL
public=$tmp/public.git
work=$tmp/work
mkdir -p "$HOME" "$tmp/bin"
: >"$GIT_CONFIG_GLOBAL"

fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok   %s\n' "$*"; }

# gitleaks, wrapped: SIMUL_TEST_MOVE="REF OID" moves a public ref while the tool
# checks. Without a real gitleaks, it reports nothing.
real_gitleaks=$(command -v gitleaks || true)
[ -n "$real_gitleaks" ] || echo "skipped: gitleaks findings (gitleaks is not installed)"
cat >"$tmp/bin/gitleaks" <<S
#!/bin/bash
[ -z "\${SIMUL_TEST_MOVE:-}" ] || git -C '$public' update-ref \$SIMUL_TEST_MOVE
[ -z '$real_gitleaks' ] || exec '$real_gitleaks' "\$@"
while [ "\$#" -gt 1 ]; do
	[ "\$1" != --report-path ] || echo '[]' >"\$2"
	shift
done
S
chmod +x "$tmp/bin/gitleaks"
export PATH=$tmp/bin:$PATH

# The public repository's root: the tools and a plugin at 1.0.0.
git init -q --bare -b main "$public"
git init -q -b main "$work"
mkdir -p "$work/tools" "$work/spheres/tools" "$work/tests" "$work/styles" "$work/dev/publish"
cp "$src/tools/push" "$src/tools/publish-release" "$src/tools/release-publish" "$src/tools/commit-msg" \
	"$src/tools/public_policy.py" "$src/tools/publish-gitleaks.toml" "$src/tools/flaky-tests" "$work/tools/"
cp "$src/spheres/tools/release-version.py" "$work/spheres/tools/"
# manifests VERSION
manifests() {
	printf 'id = "simul"\nversion = "%s"\nstyles = ["styles/a.css"]\n' "$1" >"$work/plugin.toml"
	printf 'id = "spheres"\nversion = "%s"\n' "$1" >"$work/spheres/plugin.toml"
}
manifests 1.0.0
printf '.a { color: red }\n' >"$work/styles/a.css"
printf '## Changes in 1.0.0\n\n- First.\n' >"$work/CHANGELOG.md"
printf '#!/bin/bash\n[ ! -e tests/broken ]\n' >"$work/tests/run.sh"
printf '/dev\n' >"$work/.gitignore"
printf 'zzz-private-word\nword:Quokka\n' >"$work/dev/publish/private-patterns.txt"
printf 'a private capture\n' | git hash-object --stdin >"$work/dev/publish/private-blobs.txt"
cd "$work"
git add -A
git commit -qm 'Root'
base=$(git rev-parse HEAD)
git push -q "$public" HEAD:refs/heads/main
git remote add origin "$public"
git remote set-url --push origin no-direct-push:use-tools/push
export SIMUL_PUBLIC_REMOTE=$public SIMUL_PUBLIC_ROOT=$base

remote() { git -C "$public" rev-parse -q --verify "$1" || echo none; }
# commit MESSAGE: everything in the checkout.
commit() { git add -A && git commit -qm "$1"; }
# run COMMAND...: its output in $out, its status in $rc.
run() { if out=$("$@" 2>&1); then rc=0; else rc=$?; fi; }
