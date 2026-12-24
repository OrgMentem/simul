#!/bin/sh
# Says which omp session changed which file of a repository since that file's
# last commit. Writes nothing. Tern's git views say which files changed, so no
# `git status` runs here, and with it none of the repository's filters.
#
#   changed-by.sh ROOT < request
#
# ROOT is the repository's root. The request is tab-separated:
#   S<TAB>N<TAB>SESSION_FILE  an omp session's file, X.jsonl; omp writes the
#                             files the session changed to X/changes.jsonl
#   P<TAB>PATH                a changed file, relative to ROOT
#
# Output: N<TAB>AT_MS<TAB>PATH for each session N and asked PATH whose newest
# change by that session is later than PATH's last commit; nothing else. Exit 0
# also when there is nothing.
#
# The rule: a change in the same second as the commit counts as committed. A
# change older than 14 days does not count, so one `git log` over those 14 days
# cannot miss a commit that matters. omp's format is its own: a missing
# changes.jsonl or a line of another shape gives no name, never an error. A
# path with a backslash is skipped.
PATH=${PATH:+$PATH:}/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin
CHANGED_BY_ROOT=${1%/}
CHANGED_BY_SINCE=$(($(date +%s) - 14 * 86400))
# No fetch in a partial clone; a git before 2.45 knows only the second one.
GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL=
export PATH CHANGED_BY_ROOT CHANGED_BY_SINCE GIT_NO_LAZY_FETCH GIT_ALLOW_PROTOCOL

# Bytes, not characters: names and lines are only compared.
LC_ALL=C exec awk '
# macOS names these two folders with and without /private.
function norm(p) {
	if (index(p, "/private/tmp/") == 1 || index(p, "/private/var/") == 1) return substr(p, 9)
	return p
}
BEGIN {
	root = norm(ENVIRON["CHANGED_BY_ROOT"]) "/"
	since = ENVIRON["CHANGED_BY_SINCE"] + 0
	prefix = "{\"type\":\"change\",\"at\":"
	key = "\",\"path\":\""
}
{
	split($0, field, "\t")
	if (field[1] == "S") { sessions++; id[sessions] = field[2]; session[sessions] = field[3] }
	else if (field[1] == "P") asked[substr($0, 3)] = 1
}
END {
	found = 0
	for (i = 1; i <= sessions; i++) {
		changes = session[i]
		if (!sub(/\.jsonl$/, "/changes.jsonl", changes)) continue
		while ((getline line < changes) > 0) {
			if (substr(line, 1, length(prefix)) != prefix) continue
			# The time and the path lead a line; what follows can be huge.
			start = substr(line, length(prefix) + 1, 8192)
			if (!match(start, /^[0-9]+/)) continue
			at = substr(start, 1, RLENGTH)
			j = index(start, key)
			if (!j) continue
			rest = substr(start, j + length(key))
			j = index(rest, "\"")
			if (!j) continue
			path = substr(rest, 1, j - 1)
			if (index(path, "\\")) continue
			path = norm(path)
			if (index(path, root) != 1) continue
			path = substr(path, length(root) + 1)
			if (!(path in asked) || int(at / 1000) <= since) continue
			k = i SUBSEP path
			if (!(k in newest) || at + 0 > newest[k] + 0) { newest[k] = at; found = 1 }
		}
		close(changes)
	}
	if (!found) exit 0

	# As rgit in tools/layers.sh: no lock, and no program that the repository
	# names. A failed log of a repository with a commit prints "/", which no
	# file is named.
	git = "git --no-optional-locks -c core.fsmonitor=false -c log.showSignature=false -c log.showRoot=true -c core.quotePath=false -C \"$CHANGED_BY_ROOT\""
	log_command = git " log --no-renames --diff-merges=first-parent --no-ext-diff --no-textconv --name-only --format=%x01%ct --since=\"@$CHANGED_BY_SINCE +0000\" 2>/dev/null || ! " git " rev-parse -q --verify HEAD >/dev/null 2>&1 || echo /"
	while ((log_command | getline line) > 0) {
		if (line == "/") exit 1
		if (substr(line, 1, 1) == "\001") stamp = substr(line, 2) + 0
		else if (line != "" && stamp > committed[line]) committed[line] = stamp
	}
	close(log_command)

	for (k in newest) {
		split(k, part, SUBSEP)
		if (int(newest[k] / 1000) > committed[part[2]] + 0) printf "%s\t%s\t%s\n", id[part[1]], newest[k], part[2]
	}
}'
