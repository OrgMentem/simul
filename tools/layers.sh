#!/bin/sh
# Reads git status and commits, forge counts and lists, and the repos under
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
# Forge facts come, per card folder, from the forge its origin names: GitHub
# through one `gh api graphql` call; any other host through the Forgejo API
# with the token in $XDG_CONFIG_HOME/simul/forgejo/<host> (one line; the
# token goes in a header file, never in argv). A provider may fill the
# folders neither answers.
#
# Output: {"git":{dir:{"b":branch,"def":default branch,"d":changed,"a":ahead,"t":last commit epoch,
#                     "s":subject,"f":[{"x":XY status,"p":path}],"c":[{"h":short hash,"s":subject}]}},
#          "forge":{dir:{"pr":open PRs,"is":open issues,"u":"host/owner/repo",
#                       "prs":[{"n":number,"t":title,"u":URL}],"iss":[{"n":number,"t":title,"u":URL}]}},
#          "repos":[{"n":name,"c":dir,"t":last commit epoch,"s":sessions,"l":newest session day (optional)}],
#          "forge_failed":[dir, ...]}
# The subject and lists are optional. Each list holds up to eight entries.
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
tab=$(printf '\t')

# Git gives changed paths (including each untracked file), commits to push,
# and the last commit. Without origin/HEAD, main and master count as defaults.
# A folder whose own config defines a filter driver is skipped: unknown, not clean.
: >"$tmp/git"
: >"$tmp/git.subjects"
: >"$tmp/git.paths"
: >"$tmp/git.commits"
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
		# Keep Git's path quoting; for a rename/copy, the path comes before
		# the tab and the source path after it. Count even past the list cap.
		n=$(printf '%s\n' "$s" | LAYER_DIR=$d awk -v paths="$tmp/git.paths" '
			/^#/ || !NF { next }
			{
				count++
				if (count > 8) next
				x = $2
				if ($1 == "?") {
					x = "??"
					sub(/^[?] /, "")
				} else {
					fields = ($1 == "1" ? 8 : ($1 == "2" ? 9 : ($1 == "u" ? 10 : 0)))
					if (!fields) next
					rename = ($1 == "2")
					for (i = 0; i < fields; i++) sub(/^[^ ]+ /, "")
					if (rename) sub(/\t.*/, "")
				}
				printf "%s\t%s\t%s\n", ENVIRON["LAYER_DIR"], x, $0 >> paths
			}
			END { print count + 0 }')
		last=$(rgit -C "$d" log -1 --format='%ct%x09%s' 2>/dev/null) || last=
		t=${last%%"$tab"*}
		printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$d" "$b" "$def" "$n" "$a" "${t:-0}" >>"$tmp/git"
		case $last in
			*"$tab"?*) printf '%s\t%s\n' "$d" "${last#*"$tab"}" >>"$tmp/git.subjects" ;;
		esac
		if [ "$a" -gt 0 ] && commits=$(rgit -C "$d" log --format='%h%x09%s' -n 8 '@{upstream}..HEAD' 2>/dev/null); then
			printf '%s\n' "$commits" | while IFS= read -r commit; do
				case $commit in *"$tab"*) printf '%s\t%s\n' "$d" "$commit" ;; esac
			done >>"$tmp/git.commits"
		fi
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
	repo_dirs | sort -u |
		awk -F '\t' 'FILENAME == ARGV[1] { t[$1] = $6; next } { print (($0 in t) ? t[$0] : "-") "\t" $0 }' "$tmp/git" - |
	while IFS="$tab" read -r t d; do
		[ "$t" != "-" ] || t=$(rgit -C "$d" log -1 --format=%ct 2>/dev/null)
		repo_sessions "$d"
		printf '%s\t%s\t%s\t%s\t%s\n' "${d##*/}" "$d" "${t:-0}" "$count" "$last"
	done >"$tmp/repos"
fi

# Forge gives counts and optional lists for each card folder's origin.
# A failed list call must not turn a good count into a failed repo read.
forgejo_list() {
	_code=$(limited "$CALL_S" curl -sS -m 10 -H @"$hdr" -o "$2" -w '%{http_code}' "$1" 2>/dev/null) || _code=0
	case $_code in 2??) ;; *) : >"$2" ;; esac
}
: >"$tmp/gh.map"
if [ "$want_forge" = 1 ]; then
	set -f
	have_gh=0
	command -v gh >/dev/null 2>&1 && have_gh=1
	q=''
	i=0
	order='first: 8, orderBy: {field: UPDATED_AT, direction: DESC}'
	fields='totalCount nodes { number title url }'
	for d do
		url=$(rgit -C "$d" config --get remote.origin.url 2>/dev/null) || continue
		# https://host[:port]/owner/repo, ssh://user@host[:port]/owner/repo, user@host:owner/repo
		# shellcheck disable=SC2046
		set -- $(printf '%s\n' "$url" | sed -E -n 's#^([a-z+]+://)?([^@/]*@)?([^/:]+)(:[0-9]+)?[:/]+([^/]+)/([^/]+)/?$#\3 \5 \6#p')
		[ $# = 3 ] || continue
		host=$1; o=$2; r=${3%.git}
		case "$host$o$r" in *[!A-Za-z0-9._-]*) continue ;; esac
		if [ "$host" = github.com ] && [ "$have_gh" = 1 ]; then
			q="$q r$i: repository(owner: \"$o\", name: \"$r\") { pullRequests(states: OPEN, $order) { $fields } issues(states: OPEN, $order) { $fields } }"
			printf 'r%s\t%s\t%s\n' "$i" "$d" "$host/$o/$r" >>"$tmp/gh.map"
			i=$((i + 1))
		elif [ -s "$tokens/$host" ]; then
			hdr="$tmp/h.$host"
			[ -f "$hdr" ] || printf 'Authorization: token %s\n' "$(head -n 1 "$tokens/$host" | tr -d '[:space:]')" >"$hdr"
			( api="https://$host/api/v1/repos/$o/$r"
			  code=$(curl -sS -m 10 -H @"$hdr" -o "$tmp/fj.body.$i" -w '%{http_code}' "$api" 2>/dev/null) || code=0
			  case $code in
			  2??)
				repo=$(jq -c --arg u "$host/$o/$r" '
					select(.open_pr_counter != null and .open_issues_count != null)
					| {pr: (.open_pr_counter | tonumber), is: (.open_issues_count | tonumber), u: $u}
				' "$tmp/fj.body.$i" 2>/dev/null) || { printf '%s\n' "$d" >"$tmp/faildir.fj.$i"; exit; }
				[ -n "$repo" ] || exit 0
				: >"$tmp/fj.prs.$i"
				: >"$tmp/fj.iss.$i"
				forgejo_list "$api/pulls?state=open&limit=8&sort=recentupdate" "$tmp/fj.prs.$i" &
				forgejo_list "$api/issues?state=open&type=issues&limit=8&sort=recentupdate" "$tmp/fj.iss.$i" &
				wait
				jq -nc --arg d "$d" --argjson repo "$repo" --rawfile prs "$tmp/fj.prs.$i" --rawfile iss "$tmp/fj.iss.$i" '
					def list:
						(try fromjson catch null)
						| if type == "array" then .[:8] | map(objects | {n: .number, t: .title, u: .html_url}) else [] end;
					{key: $d, value: ($repo + {prs: ($prs | list), iss: ($iss | list)} | with_entries(select(.value != [])))}
				' >"$tmp/forge.fj.$i" ;;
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
				def list:
					if type == "array" then .[:8] | map(objects | {n: .number, t: .title, u: .url}) else [] end;
				(.errors // []) as $errs
				| (.data) as $data
				| $map | split("\n") | map(select(length > 0) | split("\t"))[]
				| . as [$alias, $d, $u]
				| $data[$alias] as $v
				| if $v == null then
					(if ($data | has($alias)) and ($errs | any(.[]; ((.path // [])[0] == $alias) and .type == "NOT_FOUND")) then empty else ["fail", $d] end)
				  elif ($v.pullRequests.totalCount | type) == "number" and ($v.issues.totalCount | type) == "number" then
					["ok", ({key: $d, value: ({pr: $v.pullRequests.totalCount, is: $v.issues.totalCount, u: $u,
						prs: ($v.pullRequests.nodes | list), iss: ($v.issues.nodes | list)} | with_entries(select(.value != [])))} | tojson)]
				  else ["fail", $d] end
				| map(tostring) | join("\t")' "$tmp/gh.out" >"$tmp/gh.rows" 2>/dev/null; then
			awk -F '\t' '$1 == "ok" { print $2 }' "$tmp/gh.rows" >"$tmp/forge.gh"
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
	--rawfile subjects "$tmp/git.subjects" \
	--rawfile paths "$tmp/git.paths" \
	--rawfile commits "$tmp/git.commits" \
	--rawfile repos "$tmp/repos" \
	--slurpfile forge "$tmp/forge" \
	--rawfile faildir "$tmp/faildir" '
	def rows($s): $s | split("\n") | map(select(length > 0) | split("\t"));
	def first_tab: index("\t") as $i | [.[0:$i], .[$i+1:]];
	def text_rows($s): $s | split("\n") | map(select(length > 0) | first_tab);
	def lists($s): reduce text_rows($s)[] as [$d, $row] ({}; .[$d] += [$row | first_tab]);
	(text_rows($subjects) | map({key: .[0], value: .[1]}) | from_entries) as $ss
	| lists($paths) as $fs | lists($commits) as $cs
	| ($faildir | split("\n") | map(select(length > 0)) | unique) as $fd
	| ($forge | from_entries) as $ff
	| {
		git: (rows($git) | map(
			. as [$d, $b, $def, $n, $a, $t]
			| {key: $d, value: ({b: $b, def: ($def == "true"), d: ($n | tonumber), a: ($a | tonumber), t: ($t | tonumber)}
				+ (if $ss[$d] != null then {s: $ss[$d]} else {} end)
				+ (if $fs[$d] != null then {f: ($fs[$d] | map({x: .[0], p: .[1]}))} else {} end)
				+ (if $cs[$d] != null then {c: ($cs[$d] | map({h: .[0], s: .[1]}))} else {} end))}
		) | from_entries),
		forge: $ff,
		repos: (rows($repos) | map({n: .[0], c: .[1], t: (.[2] | tonumber), s: (.[3] | tonumber)} + (if .[4] != "" then {l: .[4]} else {} end)) | sort_by(-.t)),
		forge_failed: ($fd - ($ff | keys))
	}' 2>/dev/null
