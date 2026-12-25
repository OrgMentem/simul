#!/bin/bash
# The probe carrier for Simul's project page (host.luau runs it with the
# project's folder as the working directory; lib/probe.luau reads what it
# prints). One mode per call:
#
#   state BIN [--no-baseline]    omp's version, then one RPC `get_state` call (no
#                                model turn): the start of a new agent here; then
#                                the same call in an empty folder outside every
#                                project ("@@ baseline"): what every project
#                                starts with. --no-baseline leaves that call out:
#                                the host has one from moments before.
#   worktrees BIN                the folder's repo identity, git's worktree
#                                list, omp's list of leftover task folders and
#                                ovnfs's list of checkouts ("@@ ovnfs" and its
#                                JSON, "@@ ovnfs-missing" when no ovnfs is on
#                                PATH, "@@ ovnfs-failed <why>" when it did not
#                                answer in OVNFS_SECONDS).
#   checkouts DIR... -- NAME...  for the ovnfs checkouts the host judges
#                                leftovers: "@@ agent <id>" for each subagent
#                                session file under the live sessions' folders
#                                DIR, then "@@ files <name>" and the paths
#                                `ovnfs diff --name-only` lists for each NAME
#                                ("@@ files-failed <name> <why>" when it fails).
#                                Neither call changes a checkout's `touched`.
#   owners PATH...               the repo identity of each path (an omp task
#                                folder is a clone, so its `.git` is in `<path>/m`).
#   ignored HOW PATH ...         for each Git leftover (HOW: worktree | clone)
#                                its files that Git ignores one by one, which
#                                a removal deletes with the folder: "@@ ignored
#                                <path> <count> <digest of the list> <name> ..."
#                                (up to three names, tabs between), or "@@
#                                ignored-failed <path> <why>". A folder that
#                                Git ignores as a whole (node_modules/) is not
#                                read or named, nor is a .DS_Store. All paths
#                                share IGNORED_SECONDS.
#   remove HOW BIN FOLDER PATH [--force]
#                                removes one leftover (HOW: prunable | worktree
#                                | clone). Never git's --force, never `omp
#                                worktree clear` (that one is global). Prints
#                                "@@ ok" with an optional consequence, or "@@ refused <cause>". A
#                                prunable record goes alone (never a file of its
#                                folder), and stays when it is locked, its folder
#                                has a .git, it keeps a submodule repository, its
#                                index differs from its HEAD, or its detached HEAD
#                                has a commit that no ref, stash or other checkout
#                                holds. A clone
#                                with uncommitted changes, with a submodule (its
#                                repository kept or checked out), or with a
#                                commit or a stash that no remote holds, stays;
#                                --force (an operator at a shell: the host never
#                                passes it) removes a clone with such a commit or
#                                stash anyway, never one with uncommitted changes
#                                or a submodule.
#                                Any other argument (`--help`, `--dry-run`, a
#                                second option) is refused before anything runs.
#   remove ovnfs BIN FOLDER PATH NAME ID TOUCHED
#                                removes one ovnfs checkout with `ovnfs rm NAME
#                                --if-id ID --if-touched TOUCHED`: ovnfs refuses
#                                when the checkout changed since the page showed
#                                it, and refuses a commit that its folder's
#                                repository lacks. Never --force.
#
# Exit status is 0 unless the call itself broke.
set -u
umask 077
export GIT_OPTIONAL_LOCKS=0
export PATH="$PATH:/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin"
# The longest wait for one ovnfs call: a daemon that hangs must not take the
# whole probe.
OVNFS_SECONDS=${OVNFS_SECONDS:-5}
IGNORED_SECONDS=${IGNORED_SECONDS:-10}

mode=${1:-}
shift || true

one_line() { tr '\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//'; }
# A value that a repository chooses (a URL, a path), kept on its line and in
# its column: the host reads rows of tab-separated fields.
field() { printf '%s' "$1" | LC_ALL=C tr '\n\t' '  '; }
refuse() { printf '@@ refused %s\n' "$*"; exit 0; }

# Every git call below reads a repository the user did not necessarily set up
# (an omp task clone, a folder on a card): none of its own config may run a
# program. core.fsmonitor is a command that `git status` (and `worktree
# remove`, which runs it) executes; log.showSignature runs gpg.program. As in
# tools/layers.sh. A filter driver is no `-c` option's job: the clone check
# refuses a clone that defines one, or that has a checked-out submodule. A
# missing object is not fetched (the repo's config names what a fetch runs);
# git before 2.45 ignores that and is allowed no transport instead.
# status.showUntrackedFiles=no hides a new file from each clean check before a
# deletion (`worktree remove` runs one too).
SAFE_GIT=(env GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL= git -c core.fsmonitor=false -c log.showSignature=false -c status.showUntrackedFiles=normal)
git() { "${SAFE_GIT[@]}" "$@"; }

# A filter driver in the repo's own config (of the folder $1) is a command
# `status` runs on a file whose stat differs from the index (git has no switch
# against it), and `worktree remove` runs `status`: such a folder stays, unread.
# Filters of ~/.gitconfig (git-lfs) are the user's. $2 says what to do by hand.
own_filter() {
	[ -n "$(git -C "$1" config --local --includes --get-regexp '^filter\.' 2>/dev/null)" ] || [ -n "$(git -C "$1" config --worktree --includes --get-regexp '^filter\.' 2>/dev/null)" ]
}
refuse_own_filter() {
	if own_filter "$1"; then
		refuse "its own git config defines a filter driver, which git status would run: $2"
	fi
}

# The time limit of a look (lib/deadline.luau) stops the script's group with
# TERM. Its folders go then too, and so does a `limited` call, which is in a
# group of its own that the TERM does not reach.
scratch= base= limited_group=
cleanup() {
	[ -z "$limited_group" ] || kill -KILL -- "-$limited_group" 2>/dev/null
	[ -z "$scratch" ] || /bin/rm -rf -- "$scratch"
	[ -z "$base" ] || /bin/rm -rf -- "$base"
}
trap cleanup EXIT
trap 'exit 143' HUP INT TERM

# A folder for the ovnfs calls' output, removed when the script exits.
scratch_dir() {
	[ -z "$scratch" ] || return 0
	scratch=$(mktemp -d "${TMPDIR:-/tmp}/simul-probe.XXXXXX") || return 1
}

# Runs a command for at most OVNFS_SECONDS (then TERM, and KILL a second
# later), in a process group of its own: the signals reach its children too.
# A command it stops exits 124. Its output goes to files in the scratch folder
# (out, err), not to a pipe: no child can hold the probe open.
limited() {
	local began=$SECONDS
	/usr/bin/perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' -- "$@" >"$scratch/out" 2>"$scratch/err" &
	local pid=$!
	limited_group=$pid
	rm -f -- "$scratch/late"
	# The signals do not depend on the mark: a full disk still stops the call.
	(sleep "$OVNFS_SECONDS" && { : >"$scratch/late"; kill -TERM -- "-$pid"; sleep 1; kill -KILL -- "-$pid"; }) >/dev/null 2>&1 &
	local watcher=$!
	wait "$pid"
	local status=$?
	pkill -P "$watcher" sleep 2>/dev/null
	kill "$watcher" 2>/dev/null
	wait "$watcher" 2>/dev/null
	# The time was up (the mark, or a signal after the time when the mark
	# could not be written): whatever of the group outlived the leader's
	# TERM (a child that ignores it) goes now; the call took too long.
	if [ -e "$scratch/late" ] || { [ "$status" -ge 128 ] && [ $((SECONDS - began)) -ge "$OVNFS_SECONDS" ]; }; then
		kill -KILL -- "-$pid" 2>/dev/null
		status=124
	fi
	limited_group=
	return $status
}

# The first line of a failed ovnfs call: its error, or that it took too long.
ovnfs_why() {
	if [ "$1" -eq 124 ]; then
		printf 'ovnfs did not answer in %s seconds' "$OVNFS_SECONDS"
	else
		local first
		first=$(head -n 1 "$scratch/err")
		printf '%s' "${first:-ovnfs failed (status $1)}"
	fi
}

# Sets backend for folders that omp must tear down. A broken link still counts.
read_backend() {
	backend=
	if [ -e "$1/.omp-ovnfs-checkout.json" ] || [ -L "$1/.omp-ovnfs-checkout.json" ]; then
		backend=ovnfs
	elif [ -e "$1/.omp-retained-backend.json" ] || [ -L "$1/.omp-retained-backend.json" ]; then
		backend=native
	fi
}

case $mode in
state)
	bin=$1
	printf '@@ version %s\n' "$("$bin" --version 2>/dev/null | head -n 1)"
	printf '@@ state\n'
	printf '{"id":"1","type":"get_state"}\n' | "$bin" --mode rpc --no-session 2>/dev/null
	# An empty folder under TMPDIR (outside the home folder) has no context
	# files, skill folders, MCP files or areas from agent-areas/. Its start
	# holds only what every project gets. Same omp, close to the
	# same moment: the host shares one for two minutes (Probe.shared_baseline).
	if [ "${2:-}" != --no-baseline ] && base=$(mktemp -d "${TMPDIR:-/tmp}/simul-baseline.XXXXXX" 2>/dev/null); then
		printf '@@ baseline\n'
		(cd "$base" && printf '{"id":"1","type":"get_state"}\n' | "$bin" --mode rpc --no-session 2>/dev/null)
		rm -rf -- "$base"
	fi
	;;
worktrees)
	bin=$1
	common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || common=
	origin=$(git remote get-url origin 2>/dev/null) || origin=
	printf '@@ repo %s\t%s\n' "$(field "$common")" "$(field "$origin")"
	printf '@@ porcelain\n'
	# -z, then one line per field: a worktree whose folder name holds a line
	# break is left out, and a break in a lock or prune reason is a space.
	if [ -n "$common" ]; then
		# Git before 2.36 has no -z: its lines are taken as they are.
		{ git worktree list --porcelain -z 2>/dev/null || git worktree list --porcelain 2>/dev/null | LC_ALL=C tr '\n' '\0'; } | perl -0 -ne 'chomp; $skip = /\n/ if /^worktree /; next if $skip; tr/\n/ /; print "$_\n"'
	fi
	printf '@@ omp\n'
	"$bin" worktree list --json 2>/dev/null
	# omp's failure stays the look's: the host rejects the whole look.
	omp_status=$?
	if ! command -v ovnfs >/dev/null 2>&1; then
		printf '@@ ovnfs-missing\n'
	elif ! scratch_dir; then
		printf '@@ ovnfs-failed no temporary folder for its output\n'
	elif limited ovnfs ls --json; then
		printf '@@ ovnfs\n'
		awk 1 "$scratch/out"
	else
		printf '@@ ovnfs-failed %s\n' "$(ovnfs_why $? | one_line)"
	fi
	exit "$omp_status"
	;;
checkouts)
	dirs=()
	while [ $# -gt 0 ] && [ "$1" != -- ]; do
		dirs+=("$1")
		shift
	done
	shift || true
	# A subagent's session file sits under its parent's folder; its second
	# line is the session header with the id omp gives its bash (PI_SESSION_ID).
	# A folder or file that cannot be read leaves every subagent unknown: the
	# host then calls no checkout a leftover.
	for dir in ${dirs[@]+"${dirs[@]}"}; do
		if [ ! -d "$dir" ]; then
			# No folder: the session has no subagents, but only when its
			# parent folder can be read and lacks it (a parent that denies
			# a look hides the folder too).
			parent=$(dirname -- "$dir")
			if [ -d "$parent" ] && [ -r "$parent" ] && [ -x "$parent" ] && [ ! -e "$dir" ] && [ ! -L "$dir" ]; then
				continue
			fi
			printf '@@ agents-failed cannot read %s\n' "$dir"
			continue
		fi
		# -H: a session folder that is a link is read through it.
		find -H "$dir" -type f -name '*.jsonl' ! -name changes.jsonl -print0 2>/dev/null \
			| xargs -0 awk 'FNR > 3 { nextfile } /"type":"session"/ && match($0, /"id":"[A-Za-z0-9._-]+"/) { print "@@ agent " substr($0, RSTART + 6, RLENGTH - 7); nextfile }' 2>/dev/null
		statuses=("${PIPESTATUS[@]}")
		if [ "${statuses[0]}" -ne 0 ] || [ "${statuses[1]}" -ne 0 ]; then
			printf '@@ agents-failed cannot read %s\n' "$dir"
		fi
	done
	for name in "$@"; do
		if ! scratch_dir; then
			printf '@@ files-failed %s no temporary folder for its output\n' "$name"
		elif limited ovnfs diff "$name" --name-only; then
			printf '@@ files %s\n' "$name"
			awk 1 "$scratch/out"
		else
			printf '@@ files-failed %s %s\n' "$name" "$(ovnfs_why $? | one_line)"
		fi
	done
	;;
owners)
	for p in "$@"; do
		d=$p
		[ -e "$d/.git" ] || d=$p/m
		common=$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || common=
		origin=$(git -C "$d" remote get-url origin 2>/dev/null) || origin=
		read_backend "$p"
		printf '@@ %s\t%s\t%s\t%s\n' "$p" "$backend" "$(field "$common")" "$(field "$origin")"
	done
	;;
ignored)
	began=$SECONDS
	while [ $# -ge 2 ]; do
		how=$1 p=$2
		shift 2
		d=$p
		[ "$how" != clone ] || [ ! -d "$p/m/.git" ] || d=$p/m
		left=$((IGNORED_SECONDS - (SECONDS - began)))
		why=
		if [ ! -e "$d/.git" ]; then
			why="it is not a Git checkout"
		elif own_filter "$d"; then
			why="its own git config defines a filter driver, which git status would run"
		elif ! scratch_dir; then
			why="no temporary folder for the list"
		elif [ "$left" -le 0 ]; then
			why="Git took too long"
		else
			# `matching` names a folder that a pattern ignores as a whole, with
			# a slash at its end, and never enters it.
			OVNFS_SECONDS=$left limited "${SAFE_GIT[@]}" -C "$d" status --porcelain -z --ignored=matching --untracked-files=all --ignore-submodules=all
			status=$?
			if [ $status -eq 124 ]; then
				why="Git took too long"
			elif [ $status -ne 0 ]; then
				why=$(head -n 1 "$scratch/err" | one_line)
				why=${why:-git failed (status $status)}
			elif row=$(/usr/bin/perl -MDigest::MD5=md5_hex -0 -ne '
				chomp;
				next unless s/^!! // && !m{/\z} && !m{(?:\A|/)\.DS_Store\z};
				push @f, $_;
				END {
					# The nearest to the top first: an .env before a deep build file.
					@f = sort { ($a =~ tr{/}{}) <=> ($b =~ tr{/}{}) || $a cmp $b } @f;
					my @n = @f > 3 ? @f[0 .. 2] : @f;
					for (@n) { my $u = $_; s/[\x80-\xff]/?/g unless utf8::decode($u); s/[\x00-\x1f\x7f]/ /g; }
					print join("\t", scalar @f, md5_hex(join "\0", @f), @n);
				}' "$scratch/out"); then
				printf '@@ ignored %s\t%s\n' "$p" "$row"
			else
				why="its list of files could not be read"
			fi
		fi
		[ -z "$why" ] || printf '@@ ignored-failed %s\t%s\n' "$p" "$(field "$why")"
	done
	;;
remove)
	how=$1 bin=$2 folder=$3 target=$4
	if [ "$how" = ovnfs ]; then
		# Exactly the checkout the page showed: its name, its id and the
		# `touched` time of that look. No option, --force least of all.
		[ $# -eq 7 ] || refuse "an ovnfs removal takes a name, an id and a touched time"
		name=$5 id=$6 touched=$7
		case $name$id$touched in
		-*|*' '*|'') refuse "not an ovnfs checkout" ;;
		esac
		command -v ovnfs >/dev/null 2>&1 || refuse "ovnfs is not installed"
		scratch_dir || refuse "no temporary folder for its output"
		limited ovnfs rm "$name" "--if-id=$id" "--if-touched=$touched"
		status=$?
		if [ $status -eq 124 ]; then
			refuse "ovnfs did not answer in $OVNFS_SECONDS seconds"
		elif [ $status -ne 0 ]; then
			refuse "ovnfs refused: $(cat "$scratch/err" "$scratch/out" | one_line)"
		fi
		printf '@@ ok\n'
		exit 0
	fi
	# The whole argument list is checked before git or rm runs: the one option
	# is `--force`, and any other argument (`--help`, `--dry-run`, a second
	# option) is refused, not ignored.
	force=
	if [ $# -gt 4 ]; then
		[ "$5" = --force ] || refuse "unknown option $5"
		[ $# -eq 5 ] || refuse "unknown option $6"
		force=1
	fi
	[ -z "$force" ] || [ "$how" = clone ] || refuse "--force is for a clone only"
	read_backend "$target"
	[ -z "$backend" ] || refuse "the $backend backend must remove this folder"
	case $how in
	prunable)
		# This record only: `git worktree prune` deletes every record whose folder
		# is missing, a volume that is not mounted included. The record holds the
		# checkout's HEAD and index, so work that only they hold keeps it.
		# A folder with no .git is not the checkout (made again, or half
		# deleted): its record goes, its files stay.
		[ ! -e "$target/.git" ] && [ ! -L "$target/.git" ] || refuse "its folder is there"
		path= head= detached= locked= prunable=
		set -- # the HEADs of the other checkouts
		# No -z (Git 2.36): the page reads lines too, so sends no path with a newline.
		while IFS= read -r line; do
			case $line in
			'worktree '*) path=${line#worktree } ;;
			'HEAD '*)
				if [ "$path" = "$target" ]; then
					head=${line#HEAD }
				else
					case ${line#HEAD } in *[!0]*) set -- "$@" "${line#HEAD }" ;; esac
				fi
				;;
			detached) [ "$path" != "$target" ] || detached=1 ;;
			locked|'locked '*) [ "$path" != "$target" ] || locked=1 ;;
			prunable|'prunable '*) [ "$path" != "$target" ] || prunable=1 ;;
			esac
		done < <(git -C "$folder" worktree list --porcelain 2>/dev/null)
		[ -z "$locked" ] || refuse "it is locked"
		[ -n "$prunable" ] || refuse "Git does not list it as prunable"
		if [ -n "$detached" ]; then
			# Not `--all`: that counts this record's own HEAD.
			if git -C "$folder" rev-parse -q --verify refs/stash >/dev/null 2>&1; then
				stashes=$(git -C "$folder" log -g --format=%H refs/stash 2>&1) || refuse "git cannot read it: $(printf '%s' "$stashes" | one_line)"
				set -- "$@" $stashes
			fi
			unique=$(git -C "$folder" rev-list -n 1 "$head" --not --glob=refs/ "$@" 2>&1) || refuse "git cannot read it: $(printf '%s' "$unique" | one_line)"
			[ -z "$unique" ] || refuse "its detached HEAD has a commit that exists nowhere else"
		fi
		common=$(git -C "$folder" rev-parse --path-format=absolute --git-common-dir 2>&1) || refuse "git cannot read it: $(printf '%s' "$common" | one_line)"
		record= named=
		for d in "$common"/worktrees/*; do
			IFS= read -r link 2>/dev/null <"$d/gitdir" || continue
			raw=$link
			# Relative (worktree.useRelativePaths): from the record's folder.
			case $link in
			/*) ;;
			*) link=$(/usr/bin/perl -e 'my @p; for (split m{/}, "@ARGV") { if ($_ eq "..") { pop @p } elsif ($_ ne "" && $_ ne ".") { push @p, $_ } } print "/", join("/", @p)' -- "$d/$link") ;;
			esac
			[ "$link" = "$target/.git" ] || continue
			[ -z "$record" ] || refuse "Git has two records of it"
			record=$d named=$raw
		done
		[ -n "$record" ] || refuse "Git's record of it was not found"
		# Its submodule repositories live in the record.
		[ ! -e "$record/modules" ] || refuse "it has a submodule, whose work this check does not read"
		# Staged work: the record's index against its HEAD (the empty tree for a
		# branch with no commit). No index: nothing was checked out or staged.
		if [ -f "$record/index" ]; then
			case $head in
			*[!0]*) ;;
			*) head=$(git -C "$folder" hash-object -t tree /dev/null) ;;
			esac
			git --git-dir="$record" diff-index --cached --quiet --ignore-submodules=none "$head" -- >/dev/null 2>&1
			case $? in
			0) ;;
			1)
				# A branch moved by another writer leaves the index at the
				# commit that this checkout last had: nothing staged.
				last=$(awk 'END { print $2 }' "$record/logs/HEAD" 2>/dev/null)
				[ -n "$last" ] && git --git-dir="$record" diff-index --cached --quiet --ignore-submodules=none "$last" -- >/dev/null 2>&1 || refuse "its index differs from its HEAD"
				;;
			*) refuse "git cannot read its index" ;;
			esac
		fi
		# Not `git worktree remove`: that deletes the folder too, ignored files
		# and all, when it came back after the checks above. Only the record
		# goes, checked once more.
		[ ! -e "$target/.git" ] && [ ! -L "$target/.git" ] || refuse "its folder is there"
		[ ! -e "$record/locked" ] || refuse "it is locked"
		[ -d "$record" ] && [ ! -L "$record" ] && [ "${record%/*}" = "$common/worktrees" ] || refuse "Git's record of it is not a folder of its own"
		link=
		IFS= read -r link 2>/dev/null <"$record/gitdir"
		[ "$link" = "$named" ] || refuse "Git's record of it changed"
		rm -rf -- "$record" || refuse "rm failed"
		printf '@@ ok\n'
		;;
	worktree)
		refuse_own_filter "$target" "if you trust it, run \`git worktree remove\` yourself"
		out=$(git -C "$folder" worktree remove -- "$target" 2>&1) || refuse "git refused: $(printf '%s' "$out" | one_line)"
		printf '@@ ok\n'
		;;
	clone)
		# omp's own task folders only: under ~/.omp/wt, with omp's owner file,
		# still listed by omp as a leftover, clean, and with no commit that
		# exists nowhere else. The checks mirror what `git worktree remove` does
		# for a worktree: a dirty folder stays.
		case $target in
		/*/.omp/wt/*) ;;
		*) refuse "not an omp task folder" ;;
		esac
		case $target in
		*..*) refuse "not an omp task folder" ;;
		esac
		[ -d "$target" ] && [ ! -L "$target" ] || refuse "the folder is gone"
		[ -f "$target/.omp-isolation-owner.json" ] || refuse "no omp owner file in it"
		list=$("$bin" worktree list --json 2>/dev/null) || refuse "cannot list omp worktrees"
		python3 -I -c '
import json, sys
rows = json.load(sys.stdin)
if not isinstance(rows, list):
    sys.exit(1)
matches = [row for row in rows if row["path"] == sys.argv[1]]
if len(matches) != 1:
    sys.exit(1)
row = matches[0]
reason = row.get("orphanReason")
sys.exit(not (row.get("kind") == "task-isolation" and isinstance(reason, str) and reason))
' "$target" <<<"$list" 2>/dev/null || {
			case $? in
			126|127) refuse "cannot check the omp worktree list: python3 is not available" ;;
			*) refuse "could not confirm one leftover task folder at this path in omp's list" ;;
			esac
		}
		m=$target/m
		[ -d "$m/.git" ] || m=$target
		[ -d "$m/.git" ] || refuse "not a Git clone"
		refuse_own_filter "$m" "its work is not checked, so look before you delete it"
		# A submodule: its own changes, commits and stashes are checked nowhere
		# here, and a plain `status` runs a second status inside a checked-out
		# one, under its own config (whose filter drivers the check above never
		# reads). A clone with a submodule repository (.git/modules, which
		# `git submodule deinit` keeps) or a checked-out submodule (a .git of its
		# own in the work tree) stays, unread, --force or not, and `status`
		# never enters one. A submodule never checked out holds nothing.
		# Git 2.54's extensions.submodulePathConfig may keep a submodule's
		# repository elsewhere in .git, so such a clone stays too.
		[ ! -e "$m/.git/modules" ] || refuse "it has a submodule, whose config and work this check does not read"
		[ "$(git -C "$m" config --local --type=bool --get extensions.submodulePathConfig 2>/dev/null)" != true ] || refuse "it has a submodule, whose config and work this check does not read"
		# Its work tree must be the folder itself (no core.worktree elsewhere),
		# so the list, the status and the removal all see the same files.
		top=$(git -C "$m" rev-parse --show-toplevel 2>&1) || refuse "git cannot read it: $(printf '%s' "$top" | one_line)"
		[ "$top" = "$(cd "$m" && pwd -P)" ] || refuse "its work tree is not the folder itself"
		files=$(mktemp "${TMPDIR:-/tmp}/simul-probe.XXXXXX") || refuse "no temporary file for its file list"
		git -C "$m" ls-files --stage -z >"$files" 2>/dev/null || { rm -f "$files"; refuse "git cannot list its files"; }
		while IFS= read -r -d '' entry; do
			case $entry in
			160*) [ ! -e "$m/${entry#*	}/.git" ] || { rm -f "$files"; refuse "it has a submodule, whose config and work this check does not read"; } ;;
			esac
		done <"$files"
		rm -f "$files"
		status=$(git -C "$m" status --porcelain --ignore-submodules=dirty 2>&1) || refuse "git cannot read it: $(printf '%s' "$status" | one_line)"
		[ -z "$status" ] || refuse "it has uncommitted changes"
		# A commit that exists nowhere else: one that any ref or HEAD holds (a
		# branch, a tag, a detached HEAD, a stash, notes) and no configured
		# remote's branch holds, as far as the clone's remote-tracking refs
		# know. Reflogs are left out: they keep every commit that a rebase or
		# an amend replaced, and the remotes' old tips.
		remotes=$(git -C "$m" remote 2>&1) || refuse "git cannot read it: $(printf '%s' "$remotes" | one_line)"
		set --
		for r in $remotes; do set -- "$@" "--remotes=$r"; done
		unique=$(git -C "$m" rev-list -n 1 --all --not "$@" 2>&1) || refuse "git cannot read it: $(printf '%s' "$unique" | one_line)"
		# Any stash entry keeps the clone: `--all` sees only the newest one
		# (refs/stash), and an older entry lives in the stash reflog alone.
		stashes=$(git -C "$m" stash list 2>&1) || refuse "git cannot read it: $(printf '%s' "$stashes" | one_line)"
		note=
		if [ -n "$stashes" ] || [ -n "$unique" ]; then
			if [ -n "$stashes" ]; then
				why="it has a stash"
			elif ! git -C "$m" symbolic-ref -q HEAD >/dev/null 2>&1 && [ -n "$(git -C "$m" rev-list -n 1 HEAD --not "$@" 2>/dev/null)" ]; then
				why="its detached HEAD has a commit that exists nowhere else"
			else
				why="it has a commit that exists nowhere else"
			fi
			[ -n "$force" ] || refuse "$why"
			note=" Forced removal: $why" # c11-ok: the user can lose unpushed work.
		fi
		rm -rf -- "$target" || refuse "rm failed"
		printf '@@ ok%s\n' "$note"
		;;
	*) refuse "unknown removal $how" ;;
	esac
	;;
*)
	echo "usage: probe.sh state|worktrees|checkouts|owners|ignored|remove ..." >&2
	exit 2
	;;
esac
