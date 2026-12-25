#!/bin/sh
# Installs Tailscale, signs in and turns on automatic updates. It can also share networks or act as an exit node.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/tailscale.sh | sudo sh -s -- [--routes RANGE,RANGE] [--exit-node] [--accept-routes] [--defaults] [--verbose] [--state-dir DIR]
set -eu

version='1.1.0'
title='Tailscale setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs Tailscale, signs in and turns on automatic updates. It can also share networks or act as an exit node.'
usage='tailscale.sh [--routes RANGE,RANGE] [--exit-node] [--accept-routes] [--defaults] [--verbose] [--state-dir DIR] [--help]'

# Lines look like [HH:MM:SS] [LEVEL] [script] message. ERROR goes to stderr. DEBUG shows only with --verbose.
# Everything a run prints is also copied to a state file, for debugging: /var/log/febkosq8-utils-scripts
# as root, or ~/.local/state/febkosq8-utils-scripts otherwise. The last 10 runs of each script are kept.
state_script='tailscale'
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

# Usage: in_range NUMBER MIN MAX.
in_range() {
    case $1 in ''|0?*|*[!0-9]*|??????????*) return 1 ;; esac
    [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}

# Four numbers from 0 to 255 with no zero in front, as in RFC 3986, section 3.2.2.
is_ipv4() {
    printf '%s\n' "$1" | grep -Eq '^((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])$'
}

# Eight groups of up to four hex digits, or fewer with one :: in them.
# shortcut: refuses the form that ends in an IPv4 address, such as ::ffff:1.2.3.4. Add it if someone needs it.
is_ipv6() {
    printf '%s\n' "$1" | awk -F: '
        /[^0-9A-Fa-f:]/ || /:::/ || /::.*::/ || /^:[^:]/ || /[^:]:$/ { exit 1 }
        {
            for (i = 1; i <= NF; i++) { if (length($i) > 4) exit 1; if ($i != "") groups++ }
            exit !(/::/ ? groups <= 7 : groups == 8)
        }'
}

# An address, a slash and the bits, such as 192.168.1.0/24.
is_range() {
    case $1 in */*) ;; *) return 1 ;; esac
    if is_ipv4 "${1%/*}"; then in_range "${1##*/}" 0 32; else is_ipv6 "${1%/*}" && in_range "${1##*/}" 0 128; fi
}

check_routes() {
    [ -n "$1" ] || return 0
    # The extra comma keeps an empty last entry, so that it is refused too.
    ranges="$1,"
    set -f
    IFS=,
    for range in $ranges; do
        is_range "$range" && continue
        printf 'Not a network range: %s. Use ranges such as 192.168.1.0/24, separated by commas.\n' "${range:-nothing}"
        return 0
    done
}

main() {
    state_start "$@"
    defaults=0
    routes=
    exit_node=
    accept_routes=
    while [ $# -gt 0 ]; do
        case $1 in
            --routes) [ $# -ge 2 ] || fail "--routes needs a value."; routes=$2; shift 2 ;;
            --exit-node) exit_node=1; shift ;;
            --accept-routes) accept_routes=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            *) fail "Unknown option: $1. Usage: $usage" ;;
        esac
    done

    [ "$(id -u)" -eq 0 ] || fail "Run this script as root (use sudo)."
    check_given check_routes "$routes"
    [ -n "$routes" ] || { ask "Networks to share, separated by commas. Leave empty for none" '' check_routes; routes=$answer; }
    [ -n "$exit_node" ] || { ask_yes "Offer this device as an exit node?" n; exit_node=$answer; }
    [ -n "$accept_routes" ] || { ask_yes "Use networks shared by your other devices?" n; accept_routes=$answer; }
    debug "Routes: ${routes:-none}. Exit node: $exit_node. Accept routes: $accept_routes."
    if systemd-detect-virt --container --quiet && [ ! -c /dev/net/tun ]; then
        fail "This container has no /dev/net/tun. In Proxmox, add it under Resources > Add > Device Passthrough, then restart the container."
    fi

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0

    if command -v tailscale >/dev/null 2>&1; then
        log "Tailscale is already installed."
    else
        log "Installing Tailscale."
        curl -fsSL https://tailscale.com/install.sh -o "$work_dir/install.sh" || fail "Could not download the Tailscale installer."
        sh "$work_dir/install.sh" </dev/null
    fi
    systemctl enable --now tailscaled

    if tailscale status >/dev/null 2>&1; then
        log "This device is already signed in."
    else
        warn "Open the link below to sign in."
        tailscale up
    fi

    tailscale set --accept-dns=true
    tailscale set --auto-update=true || warn "Automatic updates are not available here. Continuing."
    if [ "$accept_routes" -eq 1 ]; then
        tailscale set --accept-routes=true
        success "This device uses networks shared by other devices."
    fi

    if [ -n "$routes" ] || [ "$exit_node" -eq 1 ]; then
        printf 'net.ipv4.ip_forward = 1\nnet.ipv6.conf.all.forwarding = 1\n' > /etc/sysctl.d/99-tailscale.conf
        debug "Wrote /etc/sysctl.d/99-tailscale.conf."
        sysctl -p /etc/sysctl.d/99-tailscale.conf
        if [ -n "$routes" ]; then
            tailscale set --advertise-routes="$routes"
            success "Shared networks: $routes"
        fi
        if [ "$exit_node" -eq 1 ]; then
            tailscale set --advertise-exit-node=true
            success "This device is offered as an exit node."
        fi
        warn "Approve this in the Tailscale admin console: https://login.tailscale.com/admin/machines"
    fi
    warn "Run firewall.sh next, so SSH also works over Tailscale."
}

main "$@"
