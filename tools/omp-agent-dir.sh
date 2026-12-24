# Source this file and call omp_agent_dir. Match omp's pi-utils/dirs.ts.
# Empty (including "default") means no named profile; an invalid name fails.
omp_profile_name() (
	LC_ALL=C
	export LC_ALL
	profile=$1
	if [ -n "$profile" ]; then
		# ECMAScript String.trim: use bytes so the shell's locale cannot change the rule.
		profile=$(OMP_PROFILE_INPUT="$profile" awk 'BEGIN {
			name = ENVIRON["OMP_PROFILE_INPUT"]
			ws = "([[:space:]]|\302\240|\341\232\200|\342\200[\200-\212\250\251\257]|\342\201\237|\343\200\200|\357\273\277)"
			sub("^" ws "+", "", name); sub(ws "+$", "", name)
			print name
		}') || exit 1
	fi
	case $profile in
		''|default) exit 0 ;;
		[!a-z0-9]*|*[!a-z0-9._-]*|*.) exit 1 ;;
	esac
	case ${profile%%.*} in
		con|prn|aux|nul|com[0-9]|lpt[0-9]) exit 1 ;;
	esac
	[ "${#profile}" -le 64 ] || exit 1
	printf '%s\n' "$profile"
)

# Normalize components like path.join, without opening the path or expanding ~.
omp_normal_path() (
	tail=$1
	head=
	while [ -n "$tail" ]; do
		part=${tail%%/*}
		case $part in
			''|.) ;;
			..) head=${head%/*} ;;
			*) head=$head/$part ;;
		esac
		[ "$part" != "$tail" ] || break
		tail=${tail#*/}
	done
	printf '%s\n' "${head:-/}"
)

# With --sessions, return omp's session store rather than its config folder;
# with --data, the folder of omp's databases (stats.db); with --root, the folder above the default agent folder (omp's config root).
omp_agent_dir() (
	raw=${OMP_PROFILE-${PI_PROFILE-}}
	profile=$(omp_profile_name "$raw") || { printf 'Invalid OMP profile "%s"\n' "$raw" >&2; exit 1; }
	root=$(omp_normal_path "$HOME/${PI_CONFIG_DIR:-.omp}") || exit 1
	root=${root%/}
	[ -z "$profile" ] || root=$root/profiles/$profile
	if [ "${1:-}" = --root ]; then printf '%s\n' "${root:-/}"; exit 0; fi
	default=$root/agent
	if [ -n "$profile" ]; then
		dir=$default
	else
		dir=${PI_CODING_AGENT_DIR:-$default}
		# An explicit default does not inherit the dir a parent exported for PI_PROFILE.
		if [ -n "${PI_PROFILE:-}" ] && [ -n "${PI_CODING_AGENT_DIR:-}" ]; then
			legacy=$(omp_profile_name "$PI_PROFILE") || legacy=
			if [ -n "$legacy" ] && [ "$dir" = "$root/profiles/$legacy/agent" ]; then dir=$default; fi
		fi
		case $dir in
			/*) ;;
			*) cwd=$(pwd -P) || exit 1; dir=$cwd/$dir ;;
		esac
		dir=$(omp_normal_path "$dir") || exit 1
	fi
	if [ "${1:-}" = --sessions ] || [ "${1:-}" = --data ]; then
		data=
		if [ "$dir" = "$default" ] && [ -n "${XDG_DATA_HOME:-}" ]; then
			case $(uname -s) in
				Darwin|Linux)
					xdg=$XDG_DATA_HOME/omp
					case $xdg in /*) ;; *) cwd=$(pwd -P) || exit 1; xdg=$cwd/$xdg ;; esac
					if [ -n "$profile" ]; then xdg=$xdg/profiles/$profile; fi
					xdg=$(omp_normal_path "$xdg") || exit 1
					if [ -e "$xdg" ]; then data=$xdg; fi ;;
			esac
		fi
		if [ "$1" = --data ]; then dir=${data:-${root:-/}}; else dir=${data:-$dir}/sessions; fi
	fi
	printf '%s\n' "$dir"
)

# The main config write path comes first; omp also reads config.yaml.
omp_config_file() {
	if [ ! -e "$1/config.yml" ] && [ -e "$1/config.yaml" ]; then
		printf '%s\n' "$1/config.yaml"
	else
		printf '%s\n' "$1/config.yml"
	fi
}
