#!/bin/sh
# Reads git status and commit dates, rumen findings, forge counts, and the
# repos under ROOTS. Writes nothing to those repositories, rumen or a forge;
# temporary files only assemble one JSON object on stdout. Git never
# refreshes the index.
#
#   layers.sh GIT RUMEN FORGE REPOS ROOTS [DIR...]
#   layers.sh have
#
# GIT, RUMEN, FORGE, REPOS are 1 or 0. ROOTS is a colon-separated list of
# folders whose git repos (one level down) are the `repos` source. DIR... are
# the folders of the cards on screen. `have` says which sources this machine
# has: {"rumen":bool,"forge":bool}.
#
# Forge counts come, per card folder, from the forge its origin names: GitHub
# through one `gh api graphql` call; any other host through the Forgejo API
# with the token in $XDG_CONFIG_HOME/agent-radar/forgejo/<host> (one line; the
# token goes in a header file, never in argv); rumen's forge entities for the
# folders neither answers.
#
# Output: {"git":{dir:{"b":branch,"def":default branch,"d":changed,"a":ahead,"t":last commit epoch}},
#          "rumen":{dir:{"o":open,"p0":n,"p1":n,"n7":opened in 7 days}},
#          "forge":{dir:{"pr":open PRs,"is":open issues}},
#          "repos":[{"n":name,"c":dir,"t":last commit epoch}]}
PATH=/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin
export PATH
umask 077
tokens=${XDG_CONFIG_HOME:-$HOME/.config}/agent-radar/forgejo

if [ "$1" = have ]; then
	rumen=false; forge=false
	command -v rumen >/dev/null 2>&1 && rumen=true
	if [ "$rumen" = true ] || command -v gh >/dev/null 2>&1; then
		forge=true
	else
		for f in "$tokens"/*; do [ -s "$f" ] && forge=true && break; done
	fi
	printf '{"rumen":%s,"forge":%s}\n' "$rumen" "$forge"
	exit 0
fi

want_git=$1; want_rumen=$2; want_forge=$3; want_repos=$4; roots=$5
shift 5
tmp=$(mktemp -d /tmp/ar-layers.XXXXXX) || exit 1
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM

# Every folder whose facts are wanted: the cards', then the repos under the roots.
: >"$tmp/dirs"
for d in "$@"; do printf '%s\n' "$d" >>"$tmp/dirs"; done
sort -u "$tmp/dirs" -o "$tmp/cards"
: >"$tmp/repos"
if [ "$want_repos" = 1 ]; then
	old_ifs=$IFS; IFS=:
	for root in $roots; do
		IFS=$old_ifs
		for d in "$root"/*/; do
			d=${d%/}
			case ${d##*/} in .*) continue ;; esac
			[ -e "$d/.git" ] || continue
			t=$(git --no-optional-locks -C "$d" log -1 --format=%ct 2>/dev/null)
			printf '%s\t%s\t%s\n' "${d##*/}" "$d" "${t:-0}" >>"$tmp/repos"
			printf '%s\n' "$d" >>"$tmp/dirs"
		done
	done
	IFS=$old_ifs
fi
sort -u "$tmp/dirs" -o "$tmp/dirs"

# Git gives changed paths (including each untracked file), commits to push,
# and the last commit. Without origin/HEAD, main and master count as defaults.
: >"$tmp/git"
if [ "$want_git" = 1 ]; then
	while IFS= read -r d; do
		[ -e "$d/.git" ] || continue
		s=$(git --no-optional-locks -C "$d" status --porcelain=v2 --branch --untracked-files=all 2>/dev/null) || continue
		b=$(printf '%s\n' "$s" | sed -n 's/^# branch\.head //p')
		def=false
		if [ "$b" = '(detached)' ]; then
			b=$(git --no-optional-locks -C "$d" rev-parse --short HEAD 2>/dev/null) || continue
		else
			default=$(git --no-optional-locks -C "$d" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)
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
		t=$(git --no-optional-locks -C "$d" log -1 --format=%ct 2>/dev/null)
		printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$d" "$b" "$def" "$n" "$a" "${t:-0}" >>"$tmp/git"
	done <"$tmp/dirs"
fi

# Rumen gives open beads per project folder.
echo '{}' >"$tmp/rumen"
if [ "$want_rumen" = 1 ] && command -v rumen >/dev/null 2>&1; then
	rumen config show --json --compact --select projects >"$tmp/cfg" 2>/dev/null || echo '{}' >"$tmp/cfg"
	rumen findings query --status open --json --compact --limit 0 --select findings >"$tmp/open" 2>/dev/null || echo '[]' >"$tmp/open"
	now=$(date +%s)
	jq -c --slurpfile cfg "$tmp/cfg" --argjson now "$now" '
		($cfg[0] | to_entries | map({key: .key, value: .value.path}) | from_entries) as $path
		| map(select(.labels != null)
			| {p: ([.labels[] | select(startswith("project:")) | ltrimstr("project:")][0]), pr: .priority,
			   new: ((.created_at // "1970-01-01T00:00:00Z") | sub("\\.[0-9]+"; "") | fromdateiso8601 > ($now - 604800))}
			| select(.p != null and $path[.p] != null) | . + {dir: $path[.p]})
		| group_by(.dir)
		| map({key: .[0].dir, value: {o: length, p0: map(select(.pr == "P0")) | length,
			p1: map(select(.pr == "P1")) | length, n7: map(select(.new)) | length}})
		| from_entries' "$tmp/open" >"$tmp/rumen" 2>/dev/null || echo '{}' >"$tmp/rumen"
fi

# Forge gives open PRs and issues of each card folder's origin, as rows
# "dir pr is" in forge.*; rumen's answers are rows "dir kind n" in fr.*.
: >"$tmp/gh.map"
if [ "$want_forge" = 1 ]; then
	set -f
	have_gh=0
	command -v gh >/dev/null 2>&1 && have_gh=1
	q=''
	i=0
	while IFS= read -r d; do
		url=$(git --no-optional-locks -C "$d" config --get remote.origin.url 2>/dev/null) || continue
		# https://host[:port]/owner/repo, ssh://user@host[:port]/owner/repo, user@host:owner/repo
		# shellcheck disable=SC2046
		set -- $(printf '%s\n' "$url" | sed -E -n 's#^([a-z+]+://)?([^@/]*@)?([^/:]+)(:[0-9]+)?[:/]+([^/]+)/([^/]+)/?$#\3 \5 \6#p')
		[ $# = 3 ] || continue
		host=$1; o=$2; r=${3%.git}
		case "$host$o$r" in *[!A-Za-z0-9._-]*) continue ;; esac
		if [ "$host" = github.com ] && [ "$have_gh" = 1 ]; then
			q="$q r$i: repository(owner: \"$o\", name: \"$r\") { pullRequests(states: OPEN) { totalCount } issues(states: OPEN) { totalCount } }"
			printf 'r%s\t%s\n' "$i" "$d" >>"$tmp/gh.map"
			i=$((i + 1))
		elif [ -s "$tokens/$host" ]; then
			hdr="$tmp/h.$host"
			[ -f "$hdr" ] || printf 'Authorization: token %s\n' "$(head -n 1 "$tokens/$host" | tr -d '[:space:]')" >"$hdr"
			( curl -fsS -m 10 -H @"$hdr" "https://$host/api/v1/repos/$o/$r" 2>/dev/null |
				jq -r --arg d "$d" 'select(.open_pr_counter != null and .open_issues_count != null) | [$d, .open_pr_counter, .open_issues_count] | @tsv' \
				>"$tmp/forge.fj.$i" ) &
			i=$((i + 1))
		fi
	done <"$tmp/cards"
	if [ -n "$q" ]; then
		# A missing repo makes gh exit 1 with the other repos' data still on stdout.
		gh api graphql -f query="{$q }" 2>/dev/null |
			jq -r --rawfile map "$tmp/gh.map" '
				($map | split("\n") | map(select(length > 0) | split("\t") | {key: .[0], value: .[1]}) | from_entries) as $dir
				| (.data // {}) | to_entries[] | select(.value != null and $dir[.key] != null)
				| [$dir[.key], .value.pullRequests.totalCount, .value.issues.totalCount] | @tsv' \
			>"$tmp/forge.gh" 2>/dev/null
	fi
	wait
	set +f
	# Rumen answers for the card folders no forge answered.
	cat "$tmp"/forge.* 2>/dev/null | cut -f1 | sort -u >"$tmp/answered"
	if command -v rumen >/dev/null 2>&1 && [ -n "$(comm -23 "$tmp/cards" "$tmp/answered")" ]; then
		[ -f "$tmp/cfg" ] || rumen config show --json --compact --select projects >"$tmp/cfg" 2>/dev/null || echo '{}' >"$tmp/cfg"
		comm -23 "$tmp/cards" "$tmp/answered" >"$tmp/rest"
		jq -r 'to_entries[] | select(.value.forge.kind == "github" or .value.forge.kind == "forgejo") | [.key, .value.path] | @tsv' "$tmp/cfg" 2>/dev/null |
			{
				while IFS="$(printf '\t')" read -r id path; do
					grep -qxF "$path" "$tmp/rest" || continue
					for kind in pr issue; do
						( rumen entity list --project "$id" --kind "$kind" --json --compact --select entities 2>/dev/null |
							jq -r --arg path "$path" --arg kind "$kind" 'if type == "array" then [$path, $kind, length] | @tsv else empty end' \
							>"$tmp/fr.$id.$kind" ) &
					done
				done
				wait
			}
	fi
fi
cat "$tmp"/forge.* 2>/dev/null >"$tmp/forge" || : >"$tmp/forge"
cat "$tmp"/fr.* 2>/dev/null >"$tmp/fr" || : >"$tmp/fr"

jq -n -c \
	--rawfile git "$tmp/git" \
	--rawfile repos "$tmp/repos" \
	--rawfile forge "$tmp/forge" \
	--rawfile fr "$tmp/fr" \
	--slurpfile rumen "$tmp/rumen" '
	def rows($s): $s | split("\n") | map(select(length > 0) | split("\t"));
	{
		git: (rows($git) | map({key: .[0], value: {b: .[1], def: (.[2] == "true"), d: (.[3] | tonumber), a: (.[4] | tonumber), t: (.[5] | tonumber)}}) | from_entries),
		rumen: $rumen[0],
		forge: (reduce rows($fr)[] as $f ({};
				.[$f[0]] = ((.[$f[0]] // {pr: 0, is: 0}) + {(if $f[1] == "pr" then "pr" else "is" end): ($f[2] | tonumber)}))
			+ (rows($forge) | map({key: .[0], value: {pr: (.[1] | tonumber), is: (.[2] | tonumber)}}) | from_entries)),
		repos: (rows($repos) | map({n: .[0], c: .[1], t: (.[2] | tonumber)}) | sort_by(-.t))
	}' 2>/dev/null
