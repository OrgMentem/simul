# Source before a reader script. Record the bytes it requests from fixture
# files, ignoring filters over pipes and files outside the fixture scope.
count_read() {
	for read_file; do :; done
	case "$read_file" in "$READ_SCOPE"*) ;; *) return 0 ;; esac
	[ -f "$read_file" ] || return 0
	read_size=$(wc -c < "$read_file")
	if [ "$1" = -c ]; then
		case "$2" in
			+*) read_size=$((read_size - ${2#+} + 1)); [ "$read_size" -ge 0 ] || read_size=0 ;;
			*) [ "$read_size" -le "$2" ] || read_size=$2 ;;
		esac
	fi
	printf '%s\n' "$read_size" >> "$READ_WORK"
}
head() { (count_read "$@"); /usr/bin/head "$@"; }
tail() { (count_read "$@"); /usr/bin/tail "$@"; }
cat() { (count_read "$@"); /bin/cat "$@"; }
