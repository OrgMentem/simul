#!/bin/sh
# Reads git status and commit dates, forge counts, and the repos under
# ROOTS. Writes nothing to those repositories or a forge; temporary files
# only assemble one JSON object on stdout. Git never refreshes the index.
# The layer providers (docs/reference/layer-providers.md) add the rest.
#
#   layers.sh GIT FORGE REPOS ROOTS SESSIONS [FORGE_DIR...] < git-folders
#   layers.sh have
#
# GIT, FORGE, REPOS are 1 or 0. ROOTS is a colon-separated list of folders
# whose repos can become project cards. Look one level below each root, or
# one more level inside a folder without .git. SESSIONS is omp's session
# directory. Git reads one folder per line on stdin. Only the current forge
# batch goes in argv, so large git reads do not exceed the argument limit.
# `have` says whether this machine can read a forge: {"forge":bool}.
#
# Forge counts come, per card folder, from the forge its origin names: GitHub
# through one `gh api graphql` call; any other host through the Forgejo API
# with the token in $XDG_CONFIG_HOME/simul/forgejo/<host> (one line; the
# token goes in a header file, never in argv). A provider may fill the
# folders neither answers.
#
# Output: {"git":{dir:{"b":branch,"def":default branch,"d":changed,"a":ahead,"t":last commit epoch}},
#          "forge":{dir:{"pr":open PRs,"is":open issues,"u":"host/owner/repo"}},
#          "repos":[{"n":name,"c":dir,"t":last commit epoch,"s":sessions,"l":newest session day (optional)}],
#          "forge_failed":[dir, ...]}
# A forge read that FAILED is not one that answered with nothing. A folder
# whose read failed (gh gave no data, or its Forgejo refused the token, was out
# of reach or had a server error) is named in "forge_failed" and has no entry
# in "forge"; the host keeps that folder's last counts (lib/layers.luau merge)
# and logs it. A repo a forge does not know (HTTP 404, a GraphQL null) is an
# answer: it has no entry and is not named. A folder whose own config defines
# a filter driver gets no git facts (see own_filter).
# The caller's PATH first (the tests put stubs there), then the places the daemon's short PATH lacks.
PATH=${PATH:+$PATH:}/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin
export PATH
umask 077
# Every git call: no lock taken, and none of the repo's own config that runs a
# program: core.fsmonitor is a command (or a daemon) the repo's .git/config
# names, log.showSignature runs its gpg.program. The repos here are folders
# found under the bases, not ones the user chose to trust, and one may be an
# unpacked archive or a copied tree the user owns (git's safe.directory check
# does not refuse that). Git has no switch against a clean filter, which
# `git status` runs on a file whose stat differs from the index: a filter
# driver in the repo's own config (.git/config, includes followed, and its
# worktree config) is a command it names too, so such a repo is not read with
# `status` (own_filter). Filters in ~/.gitconfig or the system config, such as
# git-lfs's, still run; a repo whose own config holds them (`git lfs install
# --local`) is skipped like any other. Covered: core.fsmonitor, log.showSignature
# and filter drivers of the repo's own config. Not covered: any other config
# key that some git version runs on `status`.
rgit() { git --no-optional-locks -c core.fsmonitor=false -c log.showSignature=false "$@"; }
# True when the repo in $1 defines a filter driver in its own config.
own_filter() {
	[ -n "$(git -C "$1" config --local --includes --get-regexp '^filter\.' 2>/dev/null)" ] ||
		[ -n "$(git -C "$1" config --worktree --includes --get-regexp '^filter\.' 2>/dev/null)" ]
}
# limited SECONDS COMMAND...: runs COMMAND, killed when it takes longer, so one
# hung network call does not take the whole run's time; fails like a failed
# command then. Its output belongs to the caller's redirections.
limited() {
	_s=$1; shift
	"$@" &
	_p=$!
	( sleep "$_s"; kill "$_p" ) >/dev/null 2>&1 &
	_w=$!
	wait "$_p"
	_rc=$?
	kill "$_w" 2>/dev/null
	return "$_rc"
}
CALL_S=${LAYERS_CALL_S:-15}
tokens=${XDG_CONFIG_HOME:-$HOME/.config}/simul/forgejo

if [ "$1" = have ]; then
	forge=false
	if command -v gh >/dev/null 2>&1; then
		forge=true
	else
		for f in "$tokens"/*; do [ -s "$f" ] && forge=true && break; done
	fi
	printf '{"forge":%s}\n' "$forge"
	exit 0
fi

want_git=$1; want_forge=$2; want_repos=$3; roots=$4; sessions=$5
shift 5
tmp=$(mktemp -d /tmp/ar-layers.XXXXXX) || exit 1
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM

# Git gives changed paths (including each untracked file), commits to push,
# and the last commit. Without origin/HEAD, main and master count as defaults.
# A folder whose own config defines a filter driver is skipped: unknown, not clean.
: >"$tmp/git"
if [ "$want_git" = 1 ]; then
	while IFS= read -r d || [ -n "$d" ]; do
		[ -e "$d/.git" ] || continue
		own_filter "$d" && continue
		s=$(rgit -C "$d" status --porcelain=v2 --branch --untracked-files=all 2>/dev/null) || continue
		b=$(printf '%s\n' "$s" | sed -n 's/^# branch\.head //p')
		def=false
		if [ "$b" = '(detached)' ]; then
			b=$(rgit -C "$d" rev-parse --short HEAD 2>/dev/null) || continue
		else
			default=$(rgit -C "$d" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)
			if [ -n "$default" ]; then
				[ "$b" = "${default#origin/}" ] && def=true
			else
				case $b in main|master) def=true ;; esac
			fi
		fi
		ab=$(printf '%s\n' "$s" | sed -n 's/^# branch\.ab //p')
		a=0
		if [ -n "$ab" ]; then
			a=${ab%% *}; a=${a#+}
		fi
		n=$(printf '%s\n' "$s" | grep -vc '^#')
		t=$(rgit -C "$d" log -1 --format=%ct 2>/dev/null)
		printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$d" "$b" "$def" "$n" "$a" "${t:-0}" >>"$tmp/git"
	done
fi

# A .git file (worktree) counts too. The globs skip dot folders at both
# levels. Never descend into a repo or below a grandchild of a root.
repo_dirs() {
	IFS=:
	set -f
	for root in $roots; do
		set +f
		[ -n "$root" ] || continue
		for child in "${root%/}"/*/; do
			[ -d "$child" ] || continue
			if [ -e "$child.git" ]; then
				printf '%s\n' "${child%/}"
			else
				for nested in "$child"*/; do
					[ -e "$nested.git" ] && printf '%s\n' "${nested%/}"
				done
			fi
		done
	done
}

# Match cache.slugs: prefer the home-relative name, then the absolute name.
# A transcript copied between those folders still counts as one session.
repo_sessions() {
	count=0; last=
	[ -d "$sessions" ] || return 0
	case "$1" in /*) ;; *) return 0 ;; esac
	relative=
	if [ -n "$HOME" ]; then
		case "$1" in
			"$HOME") relative=- ;;
			"$HOME"/*) relative=$(printf '%s' "${1#"$HOME"}" | tr / -) ;;
		esac
	fi
	case "$1" in
		/tmp|/tmp/*|/var|/var/*|/etc|/etc/*) whole=/private$1 ;;
		*) whole=$1 ;;
	esac
	absolute=--$(printf '%s' "${whole#/}" | tr / -)--
	previous=
	for slug in "$relative" "$absolute"; do
		[ -n "$slug" ] && [ -d "$sessions/$slug" ] || continue
		for file in "$sessions/$slug"/*.jsonl; do
			[ -f "$file" ] || continue
			name=${file##*/}
			[ -n "$previous" ] && [ -f "$previous/$name" ] && continue
			count=$((count + 1))
			case "$name" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T*)
				day=${name%%T*}
				[ "$day" \> "$last" ] && last=$day
			esac
		done
		previous=$sessions/$slug
	done
}

: >"$tmp/repos"
if [ "$want_repos" = 1 ]; then
	# Roots can overlap. Read each repo once, reusing a card's commit time.
	tab=$(printf '\t')
	repo_dirs | sort -u |
		awk -F '\t' 'FILENAME == ARGV[1] { t[$1] = $6; next } { print (($0 in t) ? t[$0] : "-") "\t" $0 }' "$tmp/git" - |
	while IFS="$tab" read -r t d; do
		[ "$t" != "-" ] || t=$(rgit -C "$d" log -1 --format=%ct 2>/dev/null)
		repo_sessions "$d"
		printf '%s\t%s\t%s\t%s\t%s\n' "${d##*/}" "$d" "${t:-0}" "$count" "$last"
	done >"$tmp/repos"
fi

# Forge gives open PRs and issues of each card folder's origin, as rows
# "dir pr is host/owner/repo" in forge.*. Simul links the counts to the
# repository's pages on https://host/owner/repo.
: >"$tmp/gh.map"
if [ "$want_forge" = 1 ]; then
	set -f
	have_gh=0
	command -v gh >/dev/null 2>&1 && have_gh=1
	q=''
	i=0
	for d do
		url=$(rgit -C "$d" config --get remote.origin.url 2>/dev/null) || continue
		# https://host[:port]/owner/repo, ssh://user@host[:port]/owner/repo, user@host:owner/repo
		# shellcheck disable=SC2046
		set -- $(printf '%s\n' "$url" | sed -E -n 's#^([a-z+]+://)?([^@/]*@)?([^/:]+)(:[0-9]+)?[:/]+([^/]+)/([^/]+)/?$#\3 \5 \6#p')
		[ $# = 3 ] || continue
		host=$1; o=$2; r=${3%.git}
		case "$host$o$r" in *[!A-Za-z0-9._-]*) continue ;; esac
		if [ "$host" = github.com ] && [ "$have_gh" = 1 ]; then
			q="$q r$i: repository(owner: \"$o\", name: \"$r\") { pullRequests(states: OPEN) { totalCount } issues(states: OPEN) { totalCount } }"
			printf 'r%s\t%s\t%s\n' "$i" "$d" "$host/$o/$r" >>"$tmp/gh.map"
			i=$((i + 1))
		elif [ -s "$tokens/$host" ]; then
			hdr="$tmp/h.$host"
			[ -f "$hdr" ] || printf 'Authorization: token %s\n' "$(head -n 1 "$tokens/$host" | tr -d '[:space:]')" >"$hdr"
			( code=$(curl -sS -m 10 -H @"$hdr" -o "$tmp/fj.body.$i" -w '%{http_code}' "https://$host/api/v1/repos/$o/$r" 2>/dev/null) || code=0
			  case $code in
			  2??) jq -r --arg d "$d" --arg u "$host/$o/$r" 'select(.open_pr_counter != null and .open_issues_count != null) | [$d, .open_pr_counter, .open_issues_count, $u] | map(tostring) | join("\t")' \
					"$tmp/fj.body.$i" >"$tmp/forge.fj.$i" 2>/dev/null || printf '%s\n' "$d" >"$tmp/faildir.fj.$i" ;;
			  401 | 403 | 429 | 5?? | 0) printf '%s\n' "$d" >"$tmp/faildir.fj.$i" ;;
			  esac ) &
			i=$((i + 1))
		fi
	done
	if [ -n "$q" ]; then
		# A missing repo makes gh exit 1 with the other repos' data still on
		# stdout; no data at all (logged out, offline, rate limited, too slow) is
		# a failure. Per repo: only a null that GitHub's own per-repo error calls
		# NOT_FOUND (its path starts with the repo's alias) is a repo it does not
		# know, which is an answer; any other null, an alias with no entry, or
		# counts that are not numbers (a rate limit, a timeout, a permission) is a
		# failure for that folder.
		limited "$CALL_S" gh api graphql -f query="{$q }" >"$tmp/gh.out" 2>/dev/null
		if jq -e '.data | type == "object"' "$tmp/gh.out" >/dev/null 2>&1 &&
			jq -r --rawfile map "$tmp/gh.map" '
				(.errors // []) as $errs
				| (.data) as $data
				| $map | split("\n") | map(select(length > 0) | split("\t"))[]
				| . as [$alias, $d, $u]
				| $data[$alias] as $v
				| if $v == null then
					(if ($data | has($alias)) and ($errs | any(.[]; ((.path // [])[0] == $alias) and .type == "NOT_FOUND")) then empty else ["fail", $d] end)
				  elif ($v.pullRequests.totalCount | type) == "number" and ($v.issues.totalCount | type) == "number" then
					["ok", $d, $v.pullRequests.totalCount, $v.issues.totalCount, $u]
				  else ["fail", $d] end
				| map(tostring) | join("\t")' "$tmp/gh.out" >"$tmp/gh.rows" 2>/dev/null; then
			awk -F '\t' -v OFS='\t' '$1 == "ok" { print $2, $3, $4, $5 }' "$tmp/gh.rows" >"$tmp/forge.gh"
			awk -F '\t' '$1 == "fail" { print $2 }' "$tmp/gh.rows" >"$tmp/faildir.gh"
		else
			cut -f2 "$tmp/gh.map" >"$tmp/faildir.gh"
		fi
	fi
	wait
	set +f
fi
cat "$tmp"/forge.* 2>/dev/null >"$tmp/forge" || : >"$tmp/forge"
cat "$tmp"/faildir.* 2>/dev/null >"$tmp/faildir" || : >"$tmp/faildir"

jq -n -c \
	--rawfile git "$tmp/git" \
	--rawfile repos "$tmp/repos" \
	--rawfile forge "$tmp/forge" \
	--rawfile faildir "$tmp/faildir" '
	def rows($s): $s | split("\n") | map(select(length > 0) | split("\t"));
	($faildir | split("\n") | map(select(length > 0)) | unique) as $fd
	| {
		git: (rows($git) | map({key: .[0], value: {b: .[1], def: (.[2] == "true"), d: (.[3] | tonumber), a: (.[4] | tonumber), t: (.[5] | tonumber)}}) | from_entries),
		forge: (rows($forge) | map({key: .[0], value: ({pr: (.[1] | tonumber), is: (.[2] | tonumber)} + (if (.[3] // "") != "" then {u: .[3]} else {} end))}) | from_entries),
		repos: (rows($repos) | map({n: .[0], c: .[1], t: (.[2] | tonumber), s: (.[3] | tonumber)} + (if .[4] != "" then {l: .[4]} else {} end)) | sort_by(-.t)),
		forge_failed: ($fd - (rows($forge) | map(.[0])))
	}' 2>/dev/null
