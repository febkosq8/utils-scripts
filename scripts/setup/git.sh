#!/bin/sh
# Installs Git if it is missing and sets the current user's name, email and preferences.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/git.sh | sh -s -- --name NAME --email EMAIL [--signing-key ID] [--github-ssh] [--defaults] [--verbose] [--state-dir DIR]
set -eu

version='1.1.0'
title='Git setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs Git if it is missing and sets the current user'\''s name, email and preferences.'
usage='git.sh --name NAME --email EMAIL [--signing-key ID] [--github-ssh] [--defaults] [--verbose] [--state-dir DIR] [--help]'

# Lines look like [HH:MM:SS] [LEVEL] [script] message. ERROR goes to stderr. DEBUG shows only with --verbose.
# Everything a run prints is also copied to a state file, for debugging: /var/log/febkosq8-utils-scripts
# as root, or ~/.local/state/febkosq8-utils-scripts otherwise. The last 10 runs of each script are kept.
state_script='git'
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

check_number() {
    case $1 in
        ''|0*|*[!0-9]*|????*) ;;
        *) [ "$1" -gt "$choose_count" ] || return 0 ;;
    esac
    printf 'Enter a number from 1 to %s, not: %s\n' "$choose_count" "${1:-nothing}"
}

# Usage: choose QUESTION DEFAULT ENTRIES. Shows a numbered list and takes a number. ENTRIES has one entry per line:
# the value, then an optional text. The value goes into $answer. A default that is the only entry is used right away.
choose() {
    answer=$2
    can_ask || return 0
    choose_count=$(printf '%s\n' "$3" | wc -l | tr -d ' ')
    choose_default=$(printf '%s\n' "$3" | awk -v want="$2" '$1 "" == want { print NR; exit }')
    if [ "$choose_count" -eq 1 ] && [ -n "$choose_default" ]; then
        log "$1: $answer. There is no other choice."
        return 0
    fi
    printf '%s\n' "$3" | awk -v at="$choose_default" '{ printf "%3d) %s%s\n", NR, $0, (NR == at ? " (default)" : "") }'
    ask "$1. Number from 1 to $choose_count" "$choose_default" check_number
    answer=$(printf '%s\n' "$3" | awk -v at="$answer" 'NR == at { print $1 }')
    debug "Chosen: $answer"
}

check_name() {
    [ -n "$1" ] || echo "Give your name. The option is --name NAME."
}

check_email() {
    if [ -z "$1" ]; then
        echo "Give your email. The option is --email EMAIL."
    elif ! printf '%s\n' "$1" | grep -Eq '^[^@[:space:]]+@[^@[:space:]]+$'; then
        printf 'Not an email address: %s. Use one such as you@example.com.\n' "$1"
    fi
}

check_signing_key() {
    gpg --list-secret-keys "$1" >/dev/null 2>&1 ||
        printf 'Signing key %s is not on this system. Import it first: gpg --import KEY_FILE\n' "$1"
}

# Lists the GPG keys that can sign: the ID, then the name.
signing_keys() {
    gpg --list-secret-keys --with-colons 2>/dev/null |
        awk -F: '$1 == "sec" { id = $5 } $1 == "uid" && id != "" { print id, $10; id = "" }'
}

main() {
    state_start "$@"
    defaults=0
    name=
    email=
    signing_key=
    github_ssh=
    while [ $# -gt 0 ]; do
        case $1 in
            --name) [ $# -ge 2 ] || fail "--name needs a value."; name=$2; shift 2 ;;
            --email) [ $# -ge 2 ] || fail "--email needs a value."; email=$2; shift 2 ;;
            --signing-key) [ $# -ge 2 ] || fail "--signing-key needs a value."; signing_key=$2; shift 2 ;;
            --github-ssh) github_ssh=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            *) fail "Unknown option: $1. Usage: $usage" ;;
        esac
    done
    [ -z "${SUDO_USER:-}" ] || fail "Run this script without sudo, so it changes your own settings."
    check_given check_name "$name"
    check_given check_email "$email"
    check_given check_signing_key "$signing_key"
    [ -n "$name" ] || { ask "Name for your commits" "$(git config --global user.name 2>/dev/null || true)" check_name; name=$answer; }
    [ -n "$email" ] || { ask "Email for your commits" "$(git config --global user.email 2>/dev/null || true)" check_email; email=$answer; }
    if [ -z "$signing_key" ]; then
        choose "GPG key that signs your commits" none "$(echo none; signing_keys)"
        [ "$answer" = none ] || signing_key=$answer
    fi
    [ -n "$github_ssh" ] || { ask_yes "Use SSH for every GitHub address?" n; github_ssh=$answer; }
    debug "Name: $name. Email: $email. Signing key: ${signing_key:-none}. GitHub SSH: $github_ssh."

    command -v git >/dev/null 2>&1 || install_packages git

    git config --global user.name "$name"
    git config --global user.email "$email"
    git config --global pull.rebase false
    success "Name and email set. Pull merges instead of rebasing."

    if [ -n "$signing_key" ]; then
        git config --global gpg.format openpgp
        git config --global gpg.program "$(command -v gpg)"
        git config --global user.signingkey "$signing_key"
        git config --global commit.gpgsign true
        success "Commits are signed with key $signing_key."
    fi

    if [ "$github_ssh" -eq 1 ]; then
        # Both addresses share one setting name, so the second one must be added, not set.
        git config --global --replace-all url.git@github.com:.insteadOf https://github.com/
        git config --global --add url.git@github.com:.insteadOf http://github.com/
        success "GitHub web addresses now use SSH."
    fi
    success "Installed: $(git --version)"
}

main "$@"
