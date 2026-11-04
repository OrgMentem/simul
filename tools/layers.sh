#!/bin/sh
# Reads git status and commit dates, rumen findings and forge counts, and the
# repos under ROOTS. Writes nothing to those repositories or rumen; temporary
# files only assemble one JSON object on stdout. Git never refreshes the index.
#
#   layers.sh GIT RUMEN REPOS ROOTS [DIR...]
#
# GIT, RUMEN, REPOS are 1 or 0. ROOTS is a colon-separated list of folders whose
# git repos (one level down) are the `repos` source. DIR... are the folders of
# the cards on screen.
#
# Output: {"git":{dir:{"b":branch,"def":default branch,"d":changed,"a":ahead,"t":last commit epoch}},
#          "rumen":{dir:{"o":open,"p0":n,"p1":n,"n7":opened in 7 days,"pr":open PRs,"is":open issues}},
#          "repos":[{"n":name,"c":dir,"t":last commit epoch}]}
PATH=/usr/bin:/bin:/opt/homebrew/bin:$HOME/.local/bin
export PATH
want_git=$1; want_rumen=$2; want_repos=$3; roots=$4
shift 4
tmp=$(mktemp -d /tmp/ar-layers.XXXXXX) || exit 1
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM

# Every folder whose facts are wanted: the cards', then the repos under the roots.
: >"$tmp/dirs"
for d in "$@"; do printf '%s\n' "$d" >>"$tmp/dirs"; done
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

# Rumen gives open beads per project folder, then open PRs and issues of the
# forge projects among the wanted folders (one network read each, in parallel).
echo '{}' >"$tmp/rumen"
: >"$tmp/forge"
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
	jq -r 'to_entries[] | select(.value.forge.kind == "github" or .value.forge.kind == "forgejo") | [.key, .value.path] | @tsv' "$tmp/cfg" 2>/dev/null |
		{
			while IFS="$(printf '\t')" read -r id path; do
				grep -qxF "$path" "$tmp/dirs" || continue
				for kind in pr issue; do
					( rumen entity list --project "$id" --kind "$kind" --json --compact --select entities 2>/dev/null |
						jq -r --arg path "$path" --arg kind "$kind" 'if type == "array" then [$path, $kind, length] | @tsv else empty end' \
						>"$tmp/forge.$id.$kind" ) &
				done
			done
			wait
		}
	cat "$tmp"/forge.* 2>/dev/null >"$tmp/forge" || : >"$tmp/forge"
fi

jq -n -c \
	--rawfile git "$tmp/git" \
	--rawfile repos "$tmp/repos" \
	--rawfile forge "$tmp/forge" \
	--slurpfile rumen "$tmp/rumen" '
	def rows($s): $s | split("\n") | map(select(length > 0) | split("\t"));
	{
		git: (rows($git) | map({key: .[0], value: {b: .[1], def: (.[2] == "true"), d: (.[3] | tonumber), a: (.[4] | tonumber), t: (.[5] | tonumber)}}) | from_entries),
		rumen: (reduce rows($forge)[] as $f ($rumen[0];
			.[$f[0]] = ((.[$f[0]] // {o: 0, p0: 0, p1: 0, n7: 0}) + {(if $f[1] == "pr" then "pr" else "is" end): ($f[2] | tonumber)}))),
		repos: (rows($repos) | map({n: .[0], c: .[1], t: (.[2] | tonumber)}) | sort_by(-.t))
	}' 2>/dev/null
