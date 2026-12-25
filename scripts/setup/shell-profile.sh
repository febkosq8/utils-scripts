#!/bin/sh
# Adds Febkosq8's shell settings to a marked block in the current user's .bashrc, and to .zshrc when asked.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/shell-profile.sh | sh -s -- [--zsh] [--default-zsh] [--defaults] [--verbose] [--state-dir DIR]
set -eu

version='1.1.0'
title='Shell profile setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Adds Febkosq8'\''s shell settings to a marked block in the current user'\''s .bashrc, and to .zshrc when asked.'
usage='shell-profile.sh [--zsh] [--default-zsh] [--defaults] [--verbose] [--state-dir DIR] [--help]'

files_url='https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup'

# Lines look like [HH:MM:SS] [LEVEL] [script] message. ERROR goes to stderr. DEBUG shows only with --verbose.
# Everything a run prints is also copied to a state file, for debugging: /var/log/febkosq8-utils-scripts
# as root, or ~/.local/state/febkosq8-utils-scripts otherwise. The last 10 runs of each script are kept.
state_script='shell-profile'
state_file=
state_t0=$(date +%s)
verbose=0

say() {
    printf '[%s] [%s] [%s] %s\n' "$(date +%H:%M:%S)" "$1" "$state_script" "$2"
}

log() {
    say INFO "$*"
}

success() {
    say SUCCESS "$*"
}

warn() {
    say WARN "$*"
}

debug() {
    if [ "$verbose" -eq 1 ]; then
        say DEBUG "$*"
    elif [ -n "$state_file" ]; then
        say DEBUG "$*" >>"$state_file"
    fi
}

fail() {
    say ERROR "$*" >&2
    exit 1
}

# Usage: took START. Prints the time since START (from date +%s), such as 1m 12s.
took() {
    took_s=$(($(date +%s) - $1))
    if [ "$took_s" -ge 60 ]; then printf '%sm %ss' $((took_s / 60)) $((took_s % 60)); else printf '%ss' "$took_s"; fi
}

# Prints a time stamp such as 25-Dec-2026_01-15-30, with the month always in English.
state_stamp() {
    LC_ALL=C date +%d-%b-%Y_%H-%M-%S
}

# Usage: state_start "$@". Answers --help, reads --state-dir, starts the state file and prints the title.
state_start() {
    state_given_dir=
    state_prev=
    for state_arg in "$@"; do
        if [ "$state_prev" = --state-dir ]; then
            state_given_dir=$state_arg
            case $state_arg in ''|-*) fail "--state-dir needs a folder." ;; esac
        elif [ "$state_arg" = -h ] || [ "$state_arg" = --help ]; then
            state_info
            printf '\nUsage: %s\n' "$usage"
            exit 0
        fi
        state_prev=$state_arg
    done
    [ "$state_prev" != --state-dir ] || fail "--state-dir needs a folder."
    state_copying=0
    state_open "$@"
    state_info
    printf '%-10s : %s\n' 'State file' "${state_file:-none}"
    state_flush
}

# Prints the name, title, description, version and repository of this script.
state_info() {
    printf '%-10s : %s\n' Script "$state_script.sh" Title "$title" Desc "$desc" Version "$version" Repo "$repo"
}

# Creates an empty state file, $state_new, in $state_dir. If the name is taken, it tries the next second.
state_create() {
    # The umask makes a new folder 0700 and the file 0600. A folder that is already there keeps its mode.
    (umask 077 && mkdir -p "$state_dir") || return 1
    while :; do
        state_new=$state_dir/$state_script-$(state_stamp).log
        # set -C refuses a file that is already there, but still opens pipes and devices, so check for those too.
        if [ ! -e "$state_new" ] && [ ! -L "$state_new" ] && (umask 077 && set -C && : >"$state_new") 2>/dev/null; then
            # shellcheck disable=SC3067 # dash, bash and busybox all have -O.
            [ -f "$state_new" ] && [ ! -L "$state_new" ] && [ -O "$state_new" ]
            return
        fi
        [ -e "$state_new" ] || [ -L "$state_new" ] || return 1
        sleep 1
    done
}

# Starts the state file and copies everything the script prints into it.
state_open() {
    if [ -n "$state_given_dir" ]; then
        case $state_given_dir in /*) ;; *) state_given_dir=$PWD/$state_given_dir ;; esac
        state_dir=$state_given_dir
    elif [ "$(id -u)" -eq 0 ]; then
        state_dir=/var/log/febkosq8-utils-scripts
    else
        state_dir=${XDG_STATE_HOME:-$HOME/.local/state}/febkosq8-utils-scripts
    fi
    if ! state_create; then
        [ -z "$state_given_dir" ] || fail "Cannot write state files to $state_dir. Choose another folder with --state-dir DIR."
        return 0
    fi
    state_tmp=$(mktemp -d) && mkfifo "$state_tmp/out" "$state_tmp/err" || return 0
    state_file=$state_new
    printf '%s\n%s.sh %s\n%s\nArgs: %s\nHost: %s\nOS: %s\nUser: %s\nStart: %s\n\n' "$title" "$state_script" "$version" "$repo" "$*" \
        "$(uname -n)" "$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release 2>/dev/null | tr -d '"')" "$(id -un)" \
        "$(state_stamp)" >>"$state_file"
    # In a shared folder the old link and files can belong to another user. That must not stop the script.
    ln -sfn "${state_file##*/}" "$state_dir/$state_script-latest.log" 2>/dev/null || :
    # Newest first by file time, as the names do not sort by date.
    # shellcheck disable=SC2010,SC2012 # The names are this script's own, with no odd characters.
    ls -t "$state_dir" | grep -x "$state_script-[0-9]\{2\}-[A-Z][a-z]\{2\}-[0-9]\{4\}_[0-9]\{2\}-[0-9]\{2\}-[0-9]\{2\}\.log" | tail -n +11 |
        while IFS= read -r state_old; do rm -f "$state_dir/$state_old" 2>/dev/null || :; done
    state_copy
    trap state_end 0
    trap 'exit 1' HUP INT TERM
}

# Copies all output from now on to the state file, through the two pipes in $state_tmp.
state_copy() {
    # Two copies, so errors still reach the screen on stderr.
    (trap '' HUP INT TERM && exec tee -a "$state_file") <"$state_tmp/out" &
    state_tee_out=$!
    (trap '' HUP INT TERM && exec tee -a "$state_file" >&2) <"$state_tmp/err" &
    state_tee_err=$!
    exec 3>&1 4>&2 >"$state_tmp/out" 2>"$state_tmp/err"
    state_copying=1
    rm -rf "$state_tmp"
}

# Stops copying, once everything printed so far is on the screen and in the state file.
state_stop() {
    [ "$state_copying" -eq 1 ] || return 0
    state_copying=0
    exec 1>&3 2>&4 3>&- 4>&-
    wait "$state_tee_out" "$state_tee_err" || :
}

# Waits until everything printed so far is on the screen. Call it before anything that writes to /dev/tty,
# as that skips the pipes and would show up first.
state_flush() {
    [ "$state_copying" -eq 1 ] || return 0
    state_stop
    if state_tmp=$(mktemp -d) && mkfifo "$state_tmp/out" "$state_tmp/err"; then
        state_copy
    else
        warn "Cannot make a temporary folder. The rest of the output is not in the state file."
    fi
}

# Usage: state_end [EXIT_CODE]. Runs on exit: prints the run time and closes the state file.
state_end() {
    state_rc=${1:-$?}
    if [ "$state_rc" -eq 0 ]; then
        state_line=$(say SUCCESS "Finished in $(took "$state_t0").")
    else
        state_line=$(say ERROR "Failed after $(took "$state_t0"), exit code $state_rc.")
    fi
    if [ -n "$state_file" ]; then
        state_stop
        say INFO "State file: $state_file" | tee -a "$state_file"
        printf '%s\n\nExit code: %s\nEnd: %s\nRun time: %s\n' "$state_line" "$state_rc" \
            "$(state_stamp)" "$(took "$state_t0")" >>"$state_file"
    fi
    if [ "$state_rc" -eq 0 ]; then printf '%s\n' "$state_line"; else printf '%s\n' "$state_line" >&2; fi
}

install_packages() {
    if command -v apt-get >/dev/null 2>&1; then
        debug "Package manager: apt."
        sudo apt-get update </dev/null
        sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" </dev/null
    elif command -v dnf >/dev/null 2>&1; then
        debug "Package manager: dnf."
        sudo dnf install -y "$@" </dev/null
    elif command -v pacman >/dev/null 2>&1; then
        debug "Package manager: pacman."
        sudo pacman -S --needed --noconfirm "$@" </dev/null
    else
        fail "This script supports apt, dnf and pacman. Install this by hand: $*"
    fi
}

# Usage: update_block FILE SETTINGS NAME. Replaces the marked block in FILE, or adds it at the end.
update_block() {
    begin="# <--Febkosq8 $3 - start-->"
    end="# <--Febkosq8 $3 - end-->"
    [ "$(head -n 1 "$2")" = "$begin" ] && [ "$(tail -n 1 "$2")" = "$end" ] || fail "The settings for $3 are incomplete."
    touch "$1"

    # Without a matching end line, removing the old block could remove your own settings.
    awk -v begin="$begin" -v end="$end" '
        $0 == begin { if (inside) exit bad = 1; inside = 1 }
        $0 == end { if (!inside) exit bad = 1; inside = 0 }
        END { exit bad || inside }
    ' "$1" || fail "The \"$begin\" and \"$end\" lines in $1 do not match up. Fix them by hand first."

    # The block stays where it is, so running this again changes nothing else in the file.
    awk -v begin="$begin" -v end="$end" -v block="$2" '
        function add() { while ((getline line < block) > 0) print line; close(block); added = 1 }
        $0 == begin { inside = 1; if (!added) add() }
        !inside { print; last = $0 }
        $0 == end { inside = 0 }
        END { if (!added) { if (last != "") print ""; add() } }
    ' "$1" > "$work_dir/new"
    # Write into the file, so its owner, permissions and any link stay the same.
    cat "$work_dir/new" > "$1"
    success "Updated $1."
}

# Questions need a terminal. Without one, or with --defaults, the default answer is used.
can_ask() {
    [ "$defaults" -eq 0 ] && ( : </dev/tty ) 2>/dev/null
}

# Usage: find_problem CHECK VALUE. CHECK is a function that prints what is wrong with VALUE, or nothing.
# The text goes into $problem. Options and questions share the CHECK functions.
find_problem() {
    case $2 in
        # Such as an arrow key, or a new line that would hide the rest from a check.
        *[[:cntrl:]]*) problem="Use plain text only, without arrow keys or new lines." ;;
        *) problem=$("$1" "$2") ;;
    esac
}

# Usage: check CHECK VALUE. Stops the script when VALUE is wrong.
check() {
    find_problem "$1" "$2"
    [ -z "$problem" ] || fail "$problem"
}

# Usage: check_given CHECK VALUE. The same, for an option that may have been left out.
check_given() {
    [ -z "$2" ] || check "$1" "$2"
}

# Usage: ask QUESTION DEFAULT CHECK. Asks again until CHECK finds nothing wrong. The reply goes into $answer.
ask() {
    if ! can_ask; then
        answer=$2
        check "$3" "$answer"
        return 0
    fi
    while :; do
        state_flush
        printf '%s%s: ' "$1" "${2:+ [$2]}" >/dev/tty
        read -r answer </dev/tty || fail "The terminal sent no more input."
        answer=${answer:-$2}
        find_problem "$3" "$answer"
        [ -n "$problem" ] || break
        say ERROR "$problem" >&2
    done
    debug "Answer to \"$1\": ${answer:-none}"
}

check_yes() {
    case $1 in
        [Yy]|[Yy][Ee][Ss]|[Nn]|[Nn][Oo]) ;;
        *) printf 'Answer y for yes or n for no, not: %s\n' "$1" ;;
    esac
}

# Usage: ask_yes QUESTION DEFAULT. DEFAULT is y or n. $answer becomes 1 for yes or 0 for no.
ask_yes() {
    ask "$1 (y/n)" "$2" check_yes
    case $answer in [Yy]*) answer=1 ;; *) answer=0 ;; esac
}

main() {
    state_start "$@"
    defaults=0
    zsh=
    default_zsh=
    while [ $# -gt 0 ]; do
        case $1 in
            --zsh) zsh=1; shift ;;
            --default-zsh) zsh=1; default_zsh=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            *) fail "Unknown option: $1. Usage: $usage" ;;
        esac
    done
    [ -z "${SUDO_USER:-}" ] || fail "Run this script without sudo, so it changes your own files."
    [ -n "$zsh" ] || { ask_yes "Also set up zsh?" n; zsh=$answer; }
    if [ -z "$default_zsh" ]; then
        default_zsh=0
        [ "$zsh" -eq 0 ] || { ask_yes "Make zsh your default shell?" n; default_zsh=$answer; }
    fi

    debug "Set up zsh: $zsh. Make zsh default: $default_zsh."
    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0

    curl -fsSL "$files_url/bashrc.bash" -o "$work_dir/bashrc.bash" || fail "Could not download bashrc.bash."
    if [ "$zsh" -eq 1 ]; then
        curl -fsSL "$files_url/zshrc.zsh" -o "$work_dir/zshrc.zsh" || fail "Could not download zshrc.zsh."
        install_packages zsh zsh-autosuggestions zsh-syntax-highlighting
    fi

    update_block "$HOME/.bashrc" "$work_dir/bashrc.bash" .bashrc
    [ "$zsh" -eq 0 ] || update_block "$HOME/.zshrc" "$work_dir/zshrc.zsh" .zshrc

    if [ "$default_zsh" -eq 1 ]; then
        sudo usermod -s "$(command -v zsh)" "$(id -un)"
        success "zsh is now your default shell."
    fi
    warn "Log out and in again to use the new settings."
}

main "$@"
