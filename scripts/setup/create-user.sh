#!/bin/sh
# Creates a sudo user and gives it SSH keys. An existing user is kept and updated.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/create-user.sh | sudo sh -s -- --user NAME [--copy-keys-from USER] [--add-keys] [--passwordless-sudo] [--defaults] [--verbose] [--state-dir DIR]
set -eu

version='1.0.0'
title='User setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Creates a sudo user and gives it SSH keys. An existing user is kept and updated.'
usage='create-user.sh --user NAME [--copy-keys-from USER] [--add-keys] [--passwordless-sudo] [--defaults] [--verbose] [--state-dir DIR] [--help]'

add_keys_url='https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/ssh/add-keys.sh'

# Lines look like [HH:MM:SS] [LEVEL] [script] message. ERROR goes to stderr. DEBUG shows only with --verbose.
# Everything a run prints is also copied to a state file, for debugging: /var/log/febkosq8-utils-scripts
# as root, or ~/.local/state/febkosq8-utils-scripts otherwise. The last 10 runs of each script are kept.
state_script='create-user'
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

# Prints a time stamp such as 25Dec2026_01-15-30, with the month always in English.
state_stamp() {
    LC_ALL=C date +%d%b%Y_%H-%M-%S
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
    ls -t "$state_dir" | grep -x "$state_script-[0-9]\{2\}[A-Z][a-z]\{2\}[0-9]\{4\}_[0-9]\{2\}-[0-9]\{2\}-[0-9]\{2\}\.log" | tail -n +11 |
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

home_of() {
    getent passwd "$1" | cut -d: -f6
}

# Questions need a terminal. Without one, or with --defaults, the default answer is used.
can_ask() {
    [ "$defaults" -eq 0 ] && ( : </dev/tty ) 2>/dev/null
}

# Usage: ask QUESTION DEFAULT. The reply goes into $answer.
ask() {
    answer=$2
    can_ask || return 0
    state_flush
    printf '%s%s: ' "$1" "${2:+ [$2]}" >/dev/tty
    IFS= read -r answer </dev/tty || answer=
    [ -n "$answer" ] || answer=$2
}

# Usage: ask_yes QUESTION. The default answer is no.
ask_yes() {
    ask "$1 (y/N)" ''
    case $answer in
        [Yy]|[Yy][Ee][Ss]) return 0 ;;
        *) return 1 ;;
    esac
}

main() {
    state_start "$@"
    defaults=0
    user=
    copy_from=
    add_keys=
    passwordless=
    while [ $# -gt 0 ]; do
        case $1 in
            --user) [ $# -ge 2 ] || fail "--user needs a value."; user=$2; shift 2 ;;
            --copy-keys-from) [ $# -ge 2 ] || fail "--copy-keys-from needs a value."; copy_from=$2; shift 2 ;;
            --add-keys) add_keys=1; shift ;;
            --passwordless-sudo) passwordless=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            *) fail "Unknown option: $1. Usage: $usage" ;;
        esac
    done

    [ "$(id -u)" -eq 0 ] || fail "Run this script as root (use sudo)."
    if [ -z "$user" ]; then
        ask "User to create or update" ''
        user=$answer
    fi
    [ -n "$user" ] || fail "Give the user name with --user NAME."
    [ "$user" != root ] || fail "Choose a user other than root."
    printf '%s\n' "$user" | grep -Eq '^[a-z_][a-z0-9_-]{0,31}$' || fail "Not a valid user name: $user"
    for tool in useradd visudo runuser; do
        command -v "$tool" >/dev/null 2>&1 || fail "$tool is missing. Run base-system.sh first."
    done

    if [ -z "$copy_from" ]; then
        ask "Copy SSH keys from which existing user? Leave empty for none" ''
        copy_from=$answer
    fi
    if [ -z "$add_keys" ]; then
        add_keys=0
        ! ask_yes "Add Febkosq8's SSH keys?" || add_keys=1
    fi
    if [ -z "$passwordless" ]; then
        passwordless=0
        ! ask_yes "Let $user use sudo without a password?" || passwordless=1
    fi

    debug "User: $user. Copy keys from: ${copy_from:-none}. Add keys: $add_keys. Passwordless sudo: $passwordless."
    source_keys=
    if [ -n "$copy_from" ]; then
        id "$copy_from" >/dev/null 2>&1 || fail "User $copy_from does not exist."
        source_keys="$(home_of "$copy_from")/.ssh/authorized_keys"
        [ -s "$source_keys" ] || fail "$source_keys is missing or empty."
    fi

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0

    if [ "$add_keys" -eq 1 ]; then
        curl -fsSL "$add_keys_url" -o "$work_dir/add-keys.sh" || fail "Could not download add-keys.sh."
    fi

    if id "$user" >/dev/null 2>&1; then
        log "User $user already exists."
    else
        useradd --create-home --shell /bin/bash "$user"
        success "User $user created."
    fi

    # Lets the user read system logs, which the login summary needs.
    ! getent group systemd-journal >/dev/null || usermod -aG systemd-journal "$user"

    user_home=$(home_of "$user")
    user_group=$(id -gn "$user")

    if [ -n "$source_keys" ]; then
        keys_file="$user_home/.ssh/authorized_keys"
        install -d -m 700 -o "$user" -g "$user_group" "$user_home/.ssh"
        [ -f "$keys_file" ] || : > "$keys_file"
        awk 'NF && !seen[$0]++' "$keys_file" "$source_keys" > "$work_dir/keys"
        install -m 600 -o "$user" -g "$user_group" "$work_dir/keys" "$keys_file"
        debug "Wrote $keys_file."
        success "SSH keys copied from $copy_from."
    fi

    if [ "$add_keys" -eq 1 ]; then
        cd /
        runuser -u "$user" -- env HOME="$user_home" sh < "$work_dir/add-keys.sh"
    fi

    # The admin group has a different name on each Linux system, so give the user a rule of their own.
    if [ "$passwordless" -eq 1 ]; then
        printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "$user" > "$work_dir/sudoers"
    else
        printf '%s ALL=(ALL:ALL) ALL\n' "$user" > "$work_dir/sudoers"
    fi
    visudo -cf "$work_dir/sudoers" >/dev/null || fail "The sudo rule is not valid. Nothing was changed for sudo."
    install -m 440 -o root -g root "$work_dir/sudoers" "/etc/sudoers.d/90-$user"
    debug "Wrote /etc/sudoers.d/90-$user."

    if [ "$passwordless" -eq 1 ]; then
        success "User $user can use sudo without a password."
    elif passwd -S "$user" | awk '{ exit $2 ~ /^PS?$/ }'; then
        # sudo asks for a password, and this user does not have one yet.
        if can_ask; then
            warn "Choose a password for $user. It is needed for sudo."
            state_flush
            passwd "$user" </dev/tty
        else
            warn "User $user has no password, so sudo will not work yet. Run: sudo passwd $user"
        fi
    fi

    if [ ! -s "$user_home/.ssh/authorized_keys" ]; then
        warn "User $user has no SSH keys yet. Add them before you run harden-ssh.sh."
    fi
    warn "Log in as $user from a new terminal before you remove any other user."
}

main "$@"
