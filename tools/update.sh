#!/bin/sh
# Simul's update check and update (lib/update.luau runs it through /bin/sh).
#
#   update.sh check PLUGIN_DIR CLI DATA_DIR
#   update.sh run KIND SOURCE DATA_DIR CLI VERSION
#   update.sh clear DATA_DIR ID
#   update.sh notes VERSION CURRENT
#
# `check` prints `key=value` lines: `kind` (install, pull, url, manual or
# none), `source` (the release clone to update from), `current` (the running
# version), `reason=nocli` if Tern's command is unavailable, and, unless the
# kind is none, one `tag=<ref>` line for each version tag of the remote and
# `answer=yes` or `answer=no`. It sends one anonymous
# `git ls-remote`: no credential helper, prompt, configured header or global
# Git configuration, and no data about the user or the agents. GitHub sees
# the network address and the time, as for any download.
#
# Kinds:
#   none     a tools/tern-release folder whose source folder is on this Mac,
#            or a link to a folder that is not a clone of the release
#            branch: no check.
#   pull     a link to a clone of the release branch.
#   install  a copy in Tern's plugin folder whose release clone
#            (SIMUL_RELEASE_DIR, default ~/.local/share/simul-release) holds
#            the same version, or that this script updated from that clone
#            before (DATA_DIR/update-source). Also a copy of a tern-release
#            folder from another Mac: with no release clone, `run` makes
#            one at the tag it installs.
#   url      a copy installed from a Git URL (`.tern-origin.json`): unsupported,
#            the notice links to the install guide.
#   manual   any other copy (pinned, or installed from another folder): the
#            notice links to the install guide.
#
# `notes` downloads the public changelog at v<VERSION>, up to 64 KiB.
# It sends only VERSION in the path. The caller uses CURRENT to filter
# the entries locally. SIMUL_UPDATE_NOTES_URL replaces the HTTPS base
# or names a fixture file directly (file://).
#
# `run` updates SOURCE to VERSION and writes its progress to
# DATA_DIR/update-run.txt (`id`, `state`, `step`, `version`, `feed`, `message`,
# `at`, `auto`): state running, done or failed. It prints the ID once it starts.
# It fetches the tag v<VERSION> from
# the remote the check asked (never the clone's own upstream) into a private
# ref, checks the top-level plugin ID and version of that one commit, refuses
# a clone with local changes or commits, fast-forwards to exactly that commit
# and, for a copy, installs a clean export of it. The new version must then
# load (`tern plugin list` shows it ready); else the run fails at step `verify`.
# An install that fails, does not start or gets a signal puts back the exact
# files that were installed, from DATA_DIR/simul-backup.*, and the clone's old
# commit; a pull puts back the old commit. If the files cannot go back, the
# backup stays and `message` has its path; the next finished update removes it.
# A linked clone never holds a tree that is not Simul. `feed=1` while a new
# omp feed that any omp profile loads from SOURCE or from the installed copy
# waits for omp restarts (DATA_DIR/update-feed; OK after a finished
# update removes it). A `done` run has a `message` only when Spheres did not
# update or start, or a Spheres link could not move (tools/spheres-links.sh).
# One run at a time (DATA_DIR/update.lock): a second run
# exits 3 and writes nothing. SIMUL_UPDATE_AUTO=1 claims VERSION in
# DATA_DIR/update-auto under the lock before any fetch. A repeat exits 4
# and writes nothing. An automatic run that finds a busy roster exits 5
# and removes its claim and run file. The install reloads the plugin: the
# process runs on, and the new VM reads the file.
#
# `clear` takes the same lock. It removes only the run with the given ID
# and, after a successful run, its feed mark. It exits 3 if locked or 1
# if there is no matching run.
#
# SIMUL_UPDATE_REMOTE replaces the remote (tests use a local bare repository).
set -u

valid_version() {
	case $1 in
		*[!0-9.]*|.*|*.|*..*|*.*.*.*) return 1 ;;
		*.*.*) return 0 ;;
		*) return 1 ;;
	esac
}

notes() (
	valid_version "$1" || return 1
	base=${SIMUL_UPDATE_NOTES_URL:-https://raw.githubusercontent.com/OrgMentem/simul}
	case $base in
		file://*) proto=file; url=$base ;;
		https://*)
			host=${base#https://}
			case ${host%%/*} in *@*) return 1 ;; esac
			proto=https
			url="${base%/}/v$1/CHANGELOG.md" ;;
		*) return 1 ;;
	esac
	# Do not print a partial download when curl reports an error.
	file=$(mktemp) || return 1
	trap 'rm -f "$file"' EXIT
	curl -q -fsS --max-time 10 --proto "=$proto" --globoff --range 0-65535 \
		--output "$file" -- "$url" || return 1
	head -c 65536 "$file"
)

if [ "${1:-}" = notes ]; then
	[ "$#" -eq 3 ] || exit 1
	notes "$2" 2>/dev/null
	exit $?
fi

# `https::` picks Git's HTTPS helper by name, so no `url.<base>.insteadOf`
# rule (the clone's own included) can turn the address into another one.
remote=${SIMUL_UPDATE_REMOTE:-https::https://github.com/OrgMentem/simul.git}
here=$(CDPATH= cd -P "$(dirname "$0")" && pwd -P)
# Inherited Git overrides (GIT_DIR, GIT_CONFIG_COUNT, …) never reach a call.
for v in $(git rev-parse --local-env-vars 2>/dev/null) GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT; do unset "$v"; done

# Git with no credential helper, no prompt, no configured headers and no
# global or system configuration: the check and the download are anonymous,
# and a private or missing repository fails at once.
# The release folder's own local Git configuration (cookies, url.insteadOf)
# still applies: only the user can set it.
qgit() {
	GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=/bin/false SSH_ASKPASS=/bin/false \
		git -c credential.helper= -c http.extraHeader= "$@"
}

phys() { (CDPATH= cd -P "$1" 2>/dev/null && pwd -P); }

# A top-level `key = "value"` of a manifest on stdin: the lines before the
# first table header (indented or not), so a block's `id` never counts.
top_field() {
	sed '/^[[:space:]]*\[/,$d' | sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"\([^\"]*\)\"[[:space:]]*\(#.*\)\{0,1\}\$/\1/p" | head -n 1
}
version_of() { top_field version <"$1"; }
# Whether version $1 is above version $2 (major.minor.patch; unreadable is 0).
above() {
	awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, ".")
		for (i = 1; i <= 3; i++) if (x[i] + 0 != y[i] + 0) exit !(x[i] + 0 > y[i] + 0); exit 1 }'
}

# A clone of the release branch whose plugin ID is simul.
release_clone() {
	[ -n "$1" ] && [ -f "$1/plugin.toml" ] || return 1
	[ "$(phys "$1")" = "$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" ] || return 1
	[ "$(git -C "$1" symbolic-ref --short -q HEAD)" = release ] || return 1
	[ "$(top_field id <"$1/plugin.toml")" = simul ]
}

# A clone of one version (`git clone --branch v1.2.3`): no branch at all, and
# exactly at a version tag. **Update** on it asks to leave that version.
pinned_clone() {
	[ -f "$1/plugin.toml" ] && [ "$(phys "$1")" = "$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" ] || return 1
	! git -C "$1" symbolic-ref -q HEAD >/dev/null || return 1
	[ -z "$(git -C "$1" for-each-ref refs/heads)" ] || return 1
	git -C "$1" describe --tags --exact-match --match 'v[0-9]*' HEAD >/dev/null 2>&1
}

# A release folder an earlier version left half made: only a .git with no
# commit and no ref (a warning about a broken one counts). It has no index
# (nothing was staged) and no remote (`git clone` writes one before it
# downloads), and nothing in it changed for 10 minutes: an earlier version's
# download, under another data folder's lock, still writes there.
half_made() {
	[ -d "$1/.git" ] && [ ! -L "$1" ] && [ ! -L "$1/.git" ] && [ "$(ls -A "$1")" = .git ] || return 1
	[ ! -e "$1/.git/index" ] || return 1
	config=$(git --git-dir="$1/.git" config --local --list 2>/dev/null) || return 1
	! printf '%s\n' "$config" | grep -q '^remote\.' || return 1
	refs=$(git --git-dir="$1/.git" for-each-ref 2>&1) || return 1
	[ -z "$refs" ] && ! git --git-dir="$1/.git" rev-parse --quiet --verify HEAD >/dev/null 2>&1 || return 1
	recent=$(find "$1/.git" -mmin -10 2>/dev/null) && [ -z "$recent" ]
}

check() {
	dir=$(phys "$1") || { echo "kind=none"; return 0; }
	cli=$2 data=$3
	echo "current=$(version_of "$dir/plugin.toml")"
	# A tools/tern-release folder whose source folder is on this Mac: that
	# Mac releases with tern-release. A copy of one on another Mac updates
	# from the public release like any copy.
	released=0
	if [ -e "$dir/.tern-release.json" ]; then
		origin=$(sed -n 's/^[[:space:]]*"source"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$dir/.tern-release.json" | head -n 1)
		if [ -z "$origin" ] || [ -e "$origin" ]; then
			echo "kind=none"
			return 0
		fi
		released=1
	fi
	if [ -z "$cli" ]; then
		printf 'kind=none\nreason=nocli\n'
		return 0
	fi
	if [ -e "$dir/.tern-origin.json" ]; then
		echo "kind=url"
	elif [ -e "$dir/.git" ]; then
		if release_clone "$dir"; then
			if ! "$cli" plugin dir >/dev/null 2>&1; then
				printf 'kind=none\nreason=nocli\n'
				return 0
			fi
			echo "kind=pull"
			echo "source=$dir"
		else
			echo "kind=none"
			return 0
		fi
	else
		# A copy sits in Tern's plugin folder; any other folder is a link.
		if ! plugins=$("$cli" plugin dir 2>/dev/null); then
			printf 'kind=none\nreason=nocli\n'
			return 0
		fi
		plugins=$(phys "$plugins") || plugins=
		if [ -z "$plugins" ] || [ "$(phys "$dir/..")" != "$plugins" ] || [ -e "$plugins/simul.path" ]; then
			echo "kind=none"
			return 0
		fi
		want_src=${SIMUL_RELEASE_DIR:-$HOME/.local/share/simul-release}
		src=$(phys "$want_src") || src=
		known=$(cat "$data/update-source" 2>/dev/null) || known=
		if [ -n "$src" ] && release_clone "$src" &&
			{ [ "$released" = 1 ] || [ "$(version_of "$src/plugin.toml")" = "$(version_of "$dir/plugin.toml")" ] || [ "$known" = "$src" ]; }; then
			echo "kind=install"
			echo "source=$src"
		elif [ "$released" = 1 ] && { { [ ! -e "$want_src" ] && [ ! -L "$want_src" ]; } || half_made "$want_src"; }; then
			# `run` makes the release clone at the version it installs.
			echo "kind=install"
			echo "source=$want_src"
		else
			echo "kind=manual"
		fi
	fi
	if out=$(cd / && qgit ls-remote --tags --refs "$remote" 'v*' 2>/dev/null); then
		printf '%s\n' "$out" | sed -n 's|^[0-9a-f]*[[:space:]]*refs/tags/\(v[0-9][0-9.]*\)$|tag=\1|p'
		echo "answer=yes"
	else
		echo "answer=no"
	fi
}

# When process $1 started, as text that stays the same for as long as it runs. Linux keeps that as ticks since
# this boot, where `ps` works it out from a wall clock that a time correction moves. Elsewhere `ps` has it.
started() {
	if [ -r "/proc/$1/stat" ] && boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null); then
		# Field 22; the command name before it can hold spaces and parentheses.
		tr '\n' ' ' <"/proc/$1/stat" | sed 's/.*) //' | awk -v boot="$boot" '{ print boot ":" $20 }'
	else
		LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null
	fi
}

# The data folder's advisory lock serializes acquire and stale recovery.
# Keep the PID lock so a script from the outgoing release still sees us.
take_lock() (
	exec 9<"$data" || exit 1
	perl -MFcntl=:flock -e 'open(my $dir, "<&=9") or exit 1; exit(flock($dir, LOCK_EX | LOCK_NB) ? 0 : 3)' || exit $?
	if ! mkdir "$lock" 2>/dev/null; then
		holder=$(cat "$lock/pid" 2>/dev/null) || holder=
		if [ -n "$holder" ]; then
			case $holder in 0* | *[!0-9]*) exit 3 ;; esac
			if kill -0 "$holder" 2>/dev/null; then
				# Another process can have a dead holder's PID: its start time then differs. A lock without one, or
				# a system that cannot give it, counts the PID as the holder.
				was=$(cat "$lock/start" 2>/dev/null) && is=$(started "$holder") &&
					[ -n "$was" ] && [ -n "$is" ] && [ "$was" != "$is" ] || exit 3
			fi
		else
			# The outgoing script might still be about to publish its PID.
			[ -n "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ] || exit 3
		fi
		mv "$lock" "$lock.stale.$$" 2>/dev/null && rm -rf "$lock.stale.$$" && mkdir "$lock" 2>/dev/null || exit 3
	fi
	# A process must publish its PID before doing work under this lock; its start time goes first.
	started $$ >"$lock/start" || :
	echo $$ >"$lock/pid" || { rm -rf "$lock"; exit 1; }
)

# Whether two folders hold the same files, links and executable bits.
same_tree() {
	perl -MFile::Find -MFile::Compare -e '
		sub tree {
			my ($root) = @_;
			my %tree;
			find({ no_chdir => 1, wanted => sub {
				my @stat = lstat($_) or die;
				$tree{substr($File::Find::name, length $root)} =
					(-l _) ? "link " . readlink($_) : (-d _) ? "folder" : ($stat[2] & 0111) ? "program" : "file";
			} }, $root);
			return %tree;
		}
		my ($x, $y) = @ARGV;
		my %x = tree($x);
		my %y = tree($y);
		exit 1 if keys %x != keys %y;
		for (keys %x) {
			exit 1 if !defined $y{$_} || $x{$_} ne $y{$_};
			exit 1 if $x{$_} =~ /^(file|program)$/ && compare("$x$_", "$y$_") != 0;
		}
	' "$1" "$2" 2>/dev/null
}

clear() {
	data=$1 expect=$2
	file=$data/update-run.txt
	lock=$data/update.lock
	[ -d "$data" ] || return 1
	take_lock || exit $?
	trap 'rm -rf "$lock"' EXIT
	[ -f "$file" ] || return 1
	found=$(sed -n 's/^id=//p' "$file")
	[ -n "$found" ] && [ "$found" = "$expect" ] || return 1
	# A matching `running` file here is abandoned: a live run owns the lock.
	if grep -qx 'state=done' "$file" && grep -qx 'feed=1' "$file"; then
		rm -f "$data/update-feed" || return 1
	fi
	rm -f "$file"
}

run() {
	kind=$1 src=$2 data=$3 cli=$4 want=$5
	# Older clipboard commands inherit the terminal's instance. When this
	# script runs from an installed copy, check it before touching either one.
	if [ "$kind" = install ] && [ "${0%/simul/tools/update.sh}" != "$0" ] && [ ! -e "$here/../.git" ]; then
		plugins=$("$cli" plugin dir 2>/dev/null) && [ -n "$plugins" ] && [ "$plugins/simul" -ef "$here/.." ] || {
			echo "Run this command in the Tern instance that supplied it" >&2
			exit 1
		}
	fi
	mkdir -p "$data" || exit 1
	file=$data/update-run.txt
	feedmark=$data/update-feed
	lock=$data/update.lock
	err=$data/update-err.txt
	attempts=$data/update-auto
	auto=0
	run_state=
	work=
	spheres_backup=
	spheres_pending=0
	fresh=0
	pinned=
	new_clone=
	backup=
	keep_backup=0
	undo= # what a failure puts back: clone, pull (the clone, which Tern runs) or copy (the clone and the installed copy)
	verified=0
	message=
	said=
	pending() { if [ -e "$feedmark" ]; then echo 1; else echo 0; fi; }
	status() { # state step message
		printf 'id=%s\nstate=%s\nstep=%s\nversion=%s\nfeed=%s\nat=%s\nmessage=%s\nauto=%s\n' \
			"$id" "$1" "$2" "$want" "$(pending)" "$at" "$3" "$auto" >"$file.tmp" &&
			mv -f "$file.tmp" "$file" || return 1
		run_state=$1 run_step=$2 said=$3
	}
	# Lock the named branch at the expected tip before changing the release
	# tree. A reset would follow HEAD if someone switched branches, even
	# to a branch at the same commit. Closing the pipe aborts a prepared
	# transaction if the checkout has changed or read-tree refuses it.
	move_release() {
		perl -MIPC::Open2 -e '
			my ($dir, $from, $to) = @ARGV;
			chdir $dir or die "$!\n";
			$SIG{$_} = "IGNORE" for qw(HUP INT TERM);
			my $pid = open2(my $out, my $in, qw(git update-ref --stdin));
			END { if ($pid) { local $?; close $in; waitpid($pid, 0) } }
			print $in "start\nupdate refs/heads/release $to $from\nprepare\n";
			die "Cannot lock the release branch\n" unless <$out> eq "start: ok\n" && <$out> eq "prepare: ok\n";
			die "The release checkout changed\n" unless
				`git symbolic-ref -q HEAD` eq "refs/heads/release\n" &&
				`git rev-parse HEAD` eq "$from\n" &&
				!system(qw(git diff-index --cached --quiet), $from, "--");
			system(qw(git read-tree -m -u), $from, $to) == 0 or exit 1;
			print $in "commit\n";
			close $in;
			waitpid($pid, 0);
			$pid = 0;
			exit($? != 0);
		' "$src" "$1" "$2"
	}
	clone_back() {
		[ "$new" = "$old" ] || move_release "$new" "$old" 2>/dev/null
	}
	# The installed files go back through Tern. If it refuses them or leaves
	# other files, they go back by a rename, staged outside its plugin folder.
	copy_back() { # ID BACKUP
		target=$plugins/$1
		same_tree "$2" "$target" && return 0
		if [ -f "$2/plugin.toml" ] && [ "$(top_field id <"$2/plugin.toml")" = "$1" ]; then
			"$cli" plugin install "$2" --force >/dev/null 2>&1
			same_tree "$2" "$target" && return 0
		fi
		hold=$(mktemp -d "$(phys "$plugins/..")/.simul-restore.XXXXXX" 2>/dev/null) || return 1
		if mkdir "$hold/new" && cp -RPp "$2/." "$hold/new/" && same_tree "$2" "$hold/new" &&
			{ [ ! -e "$target" ] || mv "$target" "$hold/failed"; }; then
			mv "$hold/new" "$target" || mv "$hold/failed" "$target"
		fi 2>/dev/null
		rm -rf "$hold"
		same_tree "$2" "$target" || return 1
		"$cli" plugin reload "$1" >/dev/null 2>&1
		return 0
	}
	restore_spheres() {
		if ! copy_back spheres "$spheres_backup"; then
			message="${message:+$message; }the installed Spheres did not go back: its backup is in $spheres_backup"
			spheres_backup=
		fi
		spheres_pending=0
	}
	# The one way back, for an error, a version that does not start and a
	# signal. Exit 1: $restore_error says what did not go back.
	restore() {
		trap '' HUP INT TERM
		what=$undo undo= restore_error=
		if ! clone_back; then
			restore_error="the release folder did not go back to its previous version"
		elif [ "$what" = pull ]; then
			"$cli" plugin reload simul >/dev/null 2>&1
		fi
		case $what in
			copy)
				if ! copy_back simul "$backup"; then
					keep_backup=1
					restore_error="${restore_error:+$restore_error; }the installed Simul did not go back: its backup is in $backup"
				fi ;;
		esac
		[ -z "$restore_error" ]
	}
	fail() {
		why=$2
		[ -z "$undo" ] || restore || why="$why; $restore_error"
		status failed "$1" "$why"
		exit 1
	}
	busy_now() {
		[ -e "$data/update-busy" ] && return 0
		# Other VMs can race to set or clear the marker. Their reports are independent.
		now=$(date +%s)
		for report in "$data"/update-busy.d/*; do
			[ -f "$report" ] && IFS=' ' read -r busy reported_at 2>/dev/null <"$report" || continue
			[ "$busy" = 1 ] || continue
			case $reported_at in '' | *[!0-9]*) continue ;; esac
			[ "$reported_at" -le "$now" ] && [ "$reported_at" -ge "$((now - 15))" ] && return 0
		done
		[ -e "$data/update-busy" ]
	}
	pause_if_busy() {
		[ "$auto" = 1 ] && busy_now || return 0
		if [ "$1" = install ]; then
			undo=
			clone_back || fail install "The release folder did not go back to its previous version"
		fi
		{ grep -Fvx -- "$want" "$attempts" >"$attempts.tmp" || [ "$?" -eq 1 ]; } &&
			mv -f "$attempts.tmp" "$attempts" && rm -f "$file" ||
			fail "$1" "Simul cannot clear the deferred update"
		run_state=
		exit 5
	}
	# Tern reports the plugin ID as loaded and ready at VERSION within
	# SIMUL_UPDATE_WAIT seconds (default 30); else $err holds its line for ID.
	loaded() { # ID VERSION
		n=0
		while :; do
			if listing=$("$cli" plugin list 2>/dev/null); then
				line=$(printf '%s\n' "$listing" | awk -v id="$1" '$1 == id { print; exit }')
				case $line in
					*" failed:"*) ;;
					"$1 $2 "*" ready") return 0 ;;
				esac
			else
				line="Cannot list Tern's plugins"
			fi
			n=$((n + 1))
			[ "$n" -lt "${SIMUL_UPDATE_WAIT:-30}" ] || break
			sleep 1
		done
		printf '%s\n' "${line:-Tern does not list $1}" >"$err"
		return 1
	}
	last() { tr '\n' ' ' <"$1" | sed 's/[[:space:]]*$//' | cut -c1-200; }
	finish() {
		trap '' HUP INT TERM
		[ "$spheres_pending" = 0 ] || restore_spheres
		[ -z "$spheres_backup" ] || rm -rf "$spheres_backup"
		if [ "$run_state" = running ] && [ "$verified" = 1 ]; then
			status done done "${message:+$message; }The update stopped before it finished with Spheres"
		elif [ "$run_state" = running ]; then
			why="The update stopped before it finished"
			[ -z "$undo" ] || restore || why="$why; $restore_error"
			status failed "$run_step" "$why"
		fi
		[ -z "$work" ] || rm -rf "$work"
		if [ "$run_state" = done ]; then
			rm -rf "$data"/simul-backup.*
		else
			[ -z "$backup" ] || [ "$keep_backup" = 1 ] || rm -rf "$backup"
		fi
		# A release clone this run made goes again unless the update finished.
		# While its temporary folder is there, it is not in place yet.
		if [ -n "$new_clone" ] && [ -e "$new_clone" ]; then
			rm -rf "$new_clone"
		elif [ "$fresh" = 1 ] && [ "$verified" = 0 ]; then
			# Never discard a branch or files added after the clone appeared.
			refs=$(git -C "$src" for-each-ref --format='%(refname) %(objectname)') &&
				[ "$refs" = "refs/heads/release $fresh_tip" ] &&
				[ "$(git -C "$src" symbolic-ref -q HEAD)" = refs/heads/release ] &&
				changes=$(git -C "$src" status --porcelain --untracked-files=all --ignored) &&
				[ -z "$changes" ] && rm -rf "$src"
		fi
		# A pinned clone stays pinned unless the update finished.
		if [ -n "$pinned" ] && [ "$verified" = 0 ]; then
			[ "$(git -C "$src" symbolic-ref -q HEAD)" = refs/heads/release ] &&
				[ "$(git -C "$src" rev-parse HEAD)" = "$pinned" ] &&
				git -C "$src" checkout --quiet --detach "$pinned" &&
				git -C "$src" update-ref -d refs/heads/release "$pinned"
		fi
		rm -rf "$lock"
		# The copied command runs in a terminal, away from the settings row.
		[ -t 1 ] || return 0
		case $run_state in
			done) echo "Simul $want is installed${said:+; $said}" ;;
			failed) printf '%s\n' "$said" ;;
		esac
	}
	take_lock || {
		code=$?
		[ ! -t 1 ] || echo "Another update of Simul runs"
		exit "$code"
	}
	trap finish EXIT
	trap 'exit 1' HUP INT TERM
	[ "${SIMUL_UPDATE_AUTO:-0}" != 1 ] || auto=1
	at=$(date +%s)
	id=$$-$at
	valid_version "$want" || fail start "Not a version: $want"
	if [ "$auto" = 1 ]; then
		[ ! -f "$attempts" ] || ! grep -Fqx -- "$want" "$attempts" || exit 4
		printf '%s\n' "$want" >>"$attempts" || exit 1
	fi
	status running fetch "" || exit 1
	printf 'id=%s\n' "$id"
	case $kind in pull|install) ;; *) fail start "This copy cannot update itself" ;; esac
	# A copy of a tern-release folder has no release clone yet: make one at
	# the tag v$want (its own commit is the one published). It is made beside
	# its place and renamed there when complete, so a killed run leaves no
	# half-made release folder.
	if [ "$kind" = install ] && half_made "$src"; then
		rm -rf "$src" || fail start "Cannot remove the unfinished release folder $src"
	fi
	if [ "$kind" = install ] && [ ! -e "$src" ] && [ ! -L "$src" ]; then
		parent=$(dirname "$src")
		stem=$parent/$(basename "$src").simul-new
		# Temporary folders of runs that were killed.
		for left in "$stem".*; do
			pid=${left#"$stem".}
			case $pid in '' | *[!0-9]*) continue ;; esac
			[ "$pid" != $$ ] && kill -0 "$pid" 2>/dev/null || rm -rf "$left"
		done
		new_clone=$stem.$$
		mkdir -p "$parent" && git init --quiet "$new_clone" 2>"$err" || fail start "Cannot make the release folder $src"
		ref=refs/simul-update/$$
		qgit -C "$new_clone" fetch --quiet --no-tags --no-write-fetch-head "$remote" "+refs/tags/v$want:$ref" 2>"$err" ||
			fail fetch "The download failed: $(last "$err")"
		git -C "$new_clone" checkout --quiet -B release "$ref" 2>"$err" || fail fetch "Cannot check out v$want: $(last "$err")"
		git -C "$new_clone" update-ref -d "$ref" 2>/dev/null
		git -C "$new_clone" remote add origin "${SIMUL_UPDATE_REMOTE:-https://github.com/OrgMentem/simul.git}" &&
			git -C "$new_clone" config branch.release.remote origin &&
			git -C "$new_clone" config branch.release.merge refs/heads/release || fail start "Cannot set up the release folder $src"
		fresh_tip=$(git -C "$new_clone" rev-parse HEAD) || fail start "Cannot read $new_clone"
		fresh=1
		# rename(2), unlike mv, never moves the clone into a folder that
		# appeared here meanwhile.
		perl -e 'rename($ARGV[0], $ARGV[1]) or die "$!\n"' "$new_clone" "$src" 2>"$err" ||
			fail start "Cannot make the release folder $src: $(last "$err")"
		# A run killed from here on must still check as an install.
		src=$(phys "$src") || fail start "Cannot locate the release folder"
		printf '%s\n' "$src" >"$data/update-source.tmp" && mv -f "$data/update-source.tmp" "$data/update-source" ||
			fail start "Cannot record the release folder"
	fi
	if [ "$kind" = install ] && [ "$auto" = 0 ] && pinned_clone "$src"; then
		pinned=$(git -C "$src" rev-parse HEAD) || fail start "Cannot read $src"
		git -C "$src" checkout --quiet -b release 2>"$err" &&
			git -C "$src" config branch.release.remote origin &&
			git -C "$src" config branch.release.merge refs/heads/release || fail start "Cannot use the release folder: $(last "$err")"
	fi
	release_clone "$src" || fail start "$src is not a clone of Simul's release branch"
	changes=$(git -C "$src" status --porcelain --untracked-files=no 2>/dev/null) || fail start "Cannot check the release folder for local changes"
	[ -z "$changes" ] || fail start "The release folder has local changes: update it by hand"
	old=$(git -C "$src" rev-parse HEAD) || fail start "Cannot read $src"
	# Before any fetch, HEAD must be a published release commit, and the fetch
	# names only it: Git never tells GitHub the IDs of local commits.
	tags=$(qgit ls-remote --tags --refs "$remote" 'v*' 2>"$err") || fail fetch "The download failed: $(last "$err")"
	printf '%s\n' "$tags" | cut -f1 | grep -qx "$old" || fail pull "The release folder has commits of its own: update it by hand"
	# The tag the check saw, from the repository the check asked, into a ref
	# of this run's own (FETCH_HEAD is shared with any other fetch).
	ref=refs/simul-update/$$
	qgit -C "$src" fetch --quiet --no-tags --no-write-fetch-head --negotiation-tip="$old" "$remote" "+refs/tags/v$want:$ref" 2>"$err" ||
		fail fetch "The download failed: $(last "$err")"
	new=$(git -C "$src" rev-parse --verify --quiet "$ref^{commit}")
	git -C "$src" update-ref -d "$ref" 2>/dev/null
	[ -n "$new" ] || fail fetch "The download has no commit"
	toml=$(git -C "$src" show "$new:plugin.toml" 2>/dev/null) || fail check "The new release has no plugin.toml"
	[ "$(printf '%s\n' "$toml" | top_field id)" = simul ] || fail check "The new release is not Simul: its plugin ID differs"
	got=$(printf '%s\n' "$toml" | top_field version)
	[ "$got" = "$want" ] || fail check "The tag v$want holds version $got"
	git -C "$src" merge-base --is-ancestor "$old" "$new" || fail pull "The release folder has commits of its own: update it by hand"
	if [ "$kind" = install ]; then
		src=$(phys "$src") || fail start "Cannot locate the release folder"
	fi
	# Whether an omp loads the feed from DIR, in the default folder, a named
	# profile or OMP_EXTENSIONS_DIR. `-ef` follows relative links and aliases.
	. "$here/omp-agent-dir.sh"
	feed_linked() { # DIR
		omp_root=$HOME/${PI_CONFIG_DIR:-.omp}
		agent=$(omp_agent_dir 2>/dev/null) || agent=
		for ext in "${agent:+$agent/extensions}" "${OMP_EXTENSIONS_DIR:-}" "$omp_root/agent/extensions" "$omp_root"/profiles/*/agent/extensions; do
			[ -n "$ext" ] && [ "$ext/simul-feed.ts" -ef "$1/omp/simul-feed.ts" ] && return 0
		done
		return 1
	}
	source_feed=0
	! feed_linked "$src" || source_feed=1
	status running pull "" || fail pull "Cannot record update progress"
	pause_if_busy pull
	# Record the release folder before the clone moves past the installed
	# copy: a run killed after the move must still check as an install, so a
	# re-run can finish it. The record names only the folder, so it is right
	# even when the install later fails or goes back.
	if [ "$kind" = install ]; then
		printf '%s\n' "$src" >"$data/update-source.tmp" && mv -f "$data/update-source.tmp" "$data/update-source" ||
			fail pull "Cannot record the release folder"
	fi
	# A checkout can switch branches during the download, even for a copy.
	# Defer signals until we know whether this run moved the release branch.
	interrupted=0
	trap 'interrupted=1' HUP INT TERM
	move_release "$old" "$new" 2>"$err" || fail pull "The pull failed: $(last "$err")"
	if [ "$old" != "$new" ]; then
		if [ "$kind" = pull ]; then undo=pull; elif [ -n "$pinned" ]; then undo=clone; fi
	fi
	trap 'exit 1' HUP INT TERM
	[ "$interrupted" = 0 ] || exit 1
	# Tests stop the run here, with the clone ahead of the installed copy.
	[ -z "${SIMUL_UPDATE_TEST_CRASH:-}" ] || kill -s "$SIMUL_UPDATE_TEST_CRASH" $$
	[ "$(git -C "$src" rev-parse HEAD)" = "$new" ] || fail pull "The release folder did not move to $want"
	# A run stopped after an earlier pull leaves the clone ahead of the
	# installed copy: $old is then not what is installed, and the feed omp
	# runs is the installed copy's.
	behind=0
	if [ "$kind" = install ]; then
		undo=clone
		status running install "" || fail install "Cannot record update progress"
		plugins=$("$cli" plugin dir 2>/dev/null) && [ -n "$plugins" ] || fail install "Simul cannot ask Tern for its plugin folder"
		[ ! -e "$plugins/simul.path" ] && [ ! -L "$plugins/simul.path" ] && [ ! -L "$plugins/simul" ] ||
			fail install "Simul is linked now: update the linked folder"
		manifest=$plugins/simul/plugin.toml
		if [ -e "$manifest" ] || [ -L "$manifest" ]; then
			[ -f "$manifest" ] && [ "$(top_field id <"$manifest")" = simul ] ||
				fail install "Cannot find the installed Simul in $plugins"
			installed=$(version_of "$manifest")
			! above "$installed" "$want" || fail install "Simul $installed is newer than $want"
		else
			# An interrupted install can leave the saved command's updater
			# but no manifest. Only that copy can identify its own folder.
			[ "$plugins/simul" -ef "$here/.." ] && [ "$0" -ef "$plugins/simul/tools/update.sh" ] &&
				[ ! -e "$plugins/simul/.git" ] || fail install "Cannot find the installed Simul in $plugins"
			installed=
		fi
		if [ "$fresh" = 0 ]; then
			[ "$installed" = "$(git -C "$src" show "$old:plugin.toml" 2>/dev/null | top_field version)" ] || behind=1
		fi
	fi
	# A new feed that omp loads from this folder waits for omp restarts; the
	# mark stays through a failed install until a finished update's OK.
	# The clone's own feed changed: an omp started since the earlier pull
	# loaded the clone's. A retry also compares the installed copy's feed
	# below, as an omp started before that pull loaded that one.
	# The feed is what omp loads: the extension and the two files it imports.
	feed_differs() {
		for name in simul-feed.ts turns.ts questions.ts; do
			[ ! -e "$1/$name" ] && [ ! -e "$2/$name" ] || cmp -s "$1/$name" "$2/$name" || return 0
		done
		return 1
	}
	new_feed=0
	if [ "$source_feed" = 1 ] && ! git -C "$src" diff --quiet "$old" "$new" -- omp/simul-feed.ts omp/turns.ts omp/questions.ts 2>/dev/null; then
		new_feed=1
	fi
	if [ "$kind" = install ]; then
		# A reader can accept a short archive. Check the writer too.
		work=$(mktemp -d "${TMPDIR:-/tmp}/simul-update.XXXXXX") || fail install "Cannot make a temporary folder"
		export_dir=$work/simul
		mkdir "$export_dir" && git -C "$src" archive "$new" >"$work/release.tar" 2>"$err" &&
			tar -xf "$work/release.tar" -C "$export_dir" 2>"$err" || fail install "Cannot export the release: $(last "$err")"
		rm -f "$work/release.tar"
		if [ "$new_feed" = 0 ] && feed_differs "$plugins/simul/omp" "$export_dir/omp" &&
			{ { [ "$behind" = 1 ] && [ "$source_feed" = 1 ]; } || feed_linked "$plugins/simul"; }; then
			new_feed=1
		fi
		# The installed files, not the clone's commit, are what goes back:
		# they can differ, also at the same version.
		backup=$(mktemp -d "$data/simul-backup.XXXXXX") && cp -RPp "$plugins/simul/." "$backup/" 2>/dev/null &&
			same_tree "$plugins/simul" "$backup" || fail install "Cannot keep a copy of the installed Simul"
		pause_if_busy install
		undo=copy
	fi
	[ "$new_feed" = 0 ] || touch "$feedmark" || fail "$run_step" "Cannot record the omp feed change"
	if [ "$kind" = install ]; then
		"$cli" plugin install "$export_dir" --force >/dev/null 2>"$err" || fail install "The install failed: $(last "$err")"
		same_tree "$export_dir" "$plugins/simul" || fail install "Tern did not install all files of Simul $want"
	else
		"$cli" plugin reload simul >/dev/null 2>"$err" || fail verify "The reload failed: $(last "$err")"
	fi
	# The new version must load. Else the previous one goes back.
	status running verify "" || fail verify "Cannot record update progress"
	if ! loaded simul "$want"; then
		reason=$(last "$err")
		if [ "$kind" = install ]; then
			was=$installed
		else
			was=$(git -C "$src" show "$old:plugin.toml" 2>/dev/null | top_field version)
		fi
		restore || fail verify "Simul $want did not start ($reason); $restore_error"
		[ -n "$was" ] || fail verify "Simul $want did not start ($reason). The previous copy was incomplete: run the update again"
		if loaded simul "$was"; then
			fail verify "Simul $want did not start ($reason), so Simul $was is back"
		fi
		fail verify "Simul $want did not start ($reason), and Simul $was did not start again: install it with the install guide's steps"
	fi
	verified=1 undo=
	# Kit draws with the styles of the installed Spheres: give an installed
	# copy the Spheres of this release too. A linked Spheres follows its own
	# folder, a newer one stays, and an absent one stays absent until Kit
	# installs it. Simul is updated whatever this gives: a Spheres that does
	# not install or start is the message.
	if [ "$kind" = install ]; then spheres_src=$export_dir/spheres; else spheres_src=$src/spheres; fi
	plugins=${plugins:-$("$cli" plugin dir 2>/dev/null)} || plugins=
	update_spheres() {
		[ -n "$plugins" ] && [ -d "$plugins/spheres" ] && [ ! -L "$plugins/spheres" ] &&
			[ ! -e "$plugins/spheres.path" ] && [ -f "$spheres_src/plugin.toml" ] || return 0
		spheres=$(version_of "$spheres_src/plugin.toml")
		if [ "$(top_field id <"$spheres_src/plugin.toml")" != spheres ] || ! valid_version "$spheres"; then
			message="Simul cannot update Spheres: the release has an invalid Spheres manifest"
			return
		fi
		if [ -f "$plugins/spheres/plugin.toml" ]; then
			if [ "$(top_field id <"$plugins/spheres/plugin.toml")" != spheres ]; then
				message="Simul cannot update Spheres: another plugin uses its folder"
				return
			fi
			above "$(version_of "$plugins/spheres/plugin.toml")" "$spheres" && return 0
		fi
		if ! { spheres_backup=$(mktemp -d "$data/spheres-backup.XXXXXX") &&
			cp -RPp "$plugins/spheres/." "$spheres_backup/" && same_tree "$plugins/spheres" "$spheres_backup"; }; then
			message="Cannot keep a copy of the installed Spheres"
			return
		fi
		spheres_pending=1
		if ! "$cli" plugin install "$spheres_src" --force >/dev/null 2>"$err"; then
			message="Simul cannot update Spheres: $(last "$err")"
		elif ! same_tree "$spheres_src" "$plugins/spheres"; then
			message="Tern did not install all files of Spheres $spheres"
		elif ! loaded spheres "$spheres"; then
			message="Spheres $spheres did not start: $(last "$err")"
		fi
		if [ -n "$message" ]; then restore_spheres; else spheres_pending=0; fi
	}
	update_spheres
	# spheres/install.sh run from a tern-release folder of another Mac links
	# into that folder, which no update moves: link the installed copy instead.
	# The update is done whatever the links give: one that stays is a message too.
	[ "$kind" != install ] || sh "$here/spheres-links.sh" "$plugins/simul" 2>"$err" ||
		message="${message:+$message; }$(last "$err")"
	status done done "$message"
}

case ${1:-} in
	check) [ "$#" -eq 4 ] || exit 2; check "$2" "$3" "$4" ;;
	run) [ "$#" -eq 6 ] || exit 2; run "$2" "$3" "$4" "$5" "$6" ;;
	clear) [ "$#" -eq 3 ] || exit 2; clear "$2" "$3" ;;
	notes) [ "$#" -eq 3 ] || exit 2; notes "$2" "$3" ;;
	*) echo "usage: update.sh check PLUGIN_DIR CLI DATA_DIR | run KIND SOURCE DATA_DIR CLI VERSION | clear DATA_DIR ID | notes VERSION CURRENT" >&2; exit 2 ;;
esac
