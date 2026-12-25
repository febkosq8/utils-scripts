#!/bin/sh
# Moves SSH to a chosen port and allows only key logins for chosen users. Undoes itself if SSH does not come back.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/harden-ssh.sh | sudo sh -s -- --port PORT --user NAME [--user NAME] [--defaults] [--verbose] [--state-dir DIR]
set -eu

version='1.0.0'
title='SSH hardening'
repo='https://github.com/febkosq8/utils-scripts'
desc='Moves SSH to a chosen port and allows only key logins for chosen users. Undoes itself if SSH does not come back.'
usage='harden-ssh.sh --port PORT --user NAME [--user NAME] [--defaults] [--verbose] [--state-dir DIR] [--help]'

main_config=/etc/ssh/sshd_config
config_dir=/etc/ssh/sshd_config.d
# sshd keeps the first value it reads, so this file must sort before the others.
config_file="$config_dir/00-harden-ssh.conf"

# Lines look like [HH:MM:SS] [LEVEL] [script] message. ERROR goes to stderr. DEBUG shows only with --verbose.
# Everything a run prints is also copied to a state file, for debugging: /var/log/febkosq8-utils-scripts
# as root, or ~/.local/state/febkosq8-utils-scripts otherwise. The last 10 runs of each script are kept.
state_script='harden-ssh'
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

restart_ssh() {
    systemctl daemon-reload
    if systemctl is-enabled --quiet "$service.socket" 2>/dev/null; then
        # Here systemd holds the port for SSH. It cannot move while the service runs.
        systemctl stop "$service.service" && systemctl restart "$service.socket"
    else
        systemctl enable --quiet "$service.service" && systemctl restart "$service.service"
    fi
}

check_firewall() {
    if command -v ufw >/dev/null 2>&1; then
        rules=$(ufw status)
        if printf '%s\n' "$rules" | grep -q '^Status: active' &&
            ! printf '%s\n' "$rules" | grep -Eq "^$port(/tcp)?[[:space:]].*ALLOW"; then
            fail "The firewall does not allow port $port. Run: sudo ufw allow $port/tcp comment 'SSH on port $port'"
        fi
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --quiet --state 2>/dev/null &&
        ! firewall-cmd --quiet --query-port="$port/tcp"; then
        fail "The firewall does not allow port $port. Run: sudo firewall-cmd --permanent --add-port=$port/tcp && sudo firewall-cmd --reload"
    fi
}

# SELinux, used by Fedora and similar systems, only lets SSH use ports marked for it.
allow_port_in_selinux() {
    command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" = Enforcing ] || return 0
    command -v semanage >/dev/null 2>&1 || fail "SELinux needs the semanage tool. Run: sudo dnf install policycoreutils-python-utils"
    if ! semanage port -l | awk '$1 == "ssh_port_t"' | tr -d ',' | tr ' ' '\n' | grep -Fxq "$port"; then
        semanage port -a -t ssh_port_t -p tcp "$port" || fail "SELinux did not allow SSH on port $port. Choose another port."
        success "SELinux now allows SSH on port $port."
    fi
}

restore() {
    if [ -s "$work_dir/previous.conf" ]; then
        cp "$work_dir/previous.conf" "$config_file"
    else
        rm -f "$config_file"
    fi
}

is_listening() {
    tries=0
    while [ "$tries" -lt 10 ]; do
        [ -z "$(ss -Hltn "sport = :$port")" ] || return 0
        tries=$((tries + 1))
        sleep 1
    done
    return 1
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

main() {
    state_start "$@"
    defaults=0
    port=
    users=
    while [ $# -gt 0 ]; do
        case $1 in
            --port) [ $# -ge 2 ] || fail "--port needs a value."; port=$2; shift 2 ;;
            --user) [ $# -ge 2 ] || fail "--user needs a value."; users="$users $2"; shift 2 ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            *) fail "Unknown option: $1. Usage: $usage" ;;
        esac
    done

    [ "$(id -u)" -eq 0 ] || fail "Run this script as root (use sudo)."
    if [ -z "$port" ]; then
        ask "SSH port to use" ''
        port=$answer
    fi
    if [ -z "$users" ]; then
        ask "Users who may log in, separated by spaces" ''
        users=${answer:+ $answer}
    fi
    [ -n "$port" ] || fail "Give the SSH port with --port PORT."
    [ -n "$users" ] || fail "Give the user who may log in with --user NAME."
    debug "Port: $port. Users: ${users# }."
    printf '%s\n' "$port" | grep -Eq '^[1-9][0-9]{0,4}$' && [ "$port" -le 65535 ] || fail "Not a valid port: $port"
    command -v sshd >/dev/null 2>&1 || fail "OpenSSH server is not installed. Install it first."
    grep -Eiq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$main_config" ||
        fail "$main_config does not include $config_dir/*.conf, so the new settings would be ignored."

    # Stop here if someone would be locked out.
    for user in $users; do
        printf '%s\n' "$user" | grep -Eq '^[a-z_][a-z0-9_-]*$' || fail "Not a valid user name: $user"
        [ "$user" != root ] || fail "Root login is turned off by this script. Choose another user."
        id "$user" >/dev/null 2>&1 || fail "User $user does not exist."
        keys_file="$(getent passwd "$user" | cut -d: -f6)/.ssh/authorized_keys"
        grep -Eq '^[^#]*(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' "$keys_file" 2>/dev/null ||
            fail "User $user has no SSH key in $keys_file. Add one first."
    done
    check_firewall

    # Debian and Ubuntu call the service ssh. Other systems call it sshd.
    service=sshd
    ! systemctl cat ssh.service >/dev/null 2>&1 || service=ssh

    # Port adds up across files, so a second Port line would keep another port open.
    write_port=1
    for file in "$main_config" "$config_dir"/*.conf; do
        [ -f "$file" ] && [ "$file" != "$config_file" ] || continue
        for other_port in $(awk 'tolower($1) == "port" { print $2 }' "$file"); do
            [ "$other_port" = "$port" ] || fail "$file already sets port $other_port. Remove that line and run this again."
            write_port=0
        done
    done
    debug "SSH service: $service. Write Port line: $write_port."

    allow_port_in_selinux

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0
    [ ! -f "$config_file" ] || cp "$config_file" "$work_dir/previous.conf"

    log "Writing $config_file."
    {
        printf '# Written by harden-ssh.sh. Running it again replaces this file.\n'
        [ "$write_port" -eq 0 ] || printf 'Port %s\n' "$port"
        printf 'PermitRootLogin no\n'
        printf 'PermitEmptyPasswords no\n'
        printf 'PubkeyAuthentication yes\n'
        printf 'PasswordAuthentication no\n'
        printf 'KbdInteractiveAuthentication no\n'
        printf 'X11Forwarding no\n'
        printf 'MaxAuthTries 3\n'
        printf 'AllowUsers%s\n' "$users"
    } > "$work_dir/new.conf"
    install -m 644 "$work_dir/new.conf" "$config_file"
    debug "Wrote $config_file."

    # sshd refuses to check its settings without this folder.
    mkdir -p /run/sshd
    if ! sshd -t; then
        restore
        fail "SSH did not accept the settings. The old settings are back."
    fi
    # Some OpenSSH versions print these names with capital letters.
    if ! sshd -T > "$work_dir/effective"; then
        restore
        fail "Could not read the SSH settings. The old settings are back."
    fi
    effective=$(tr '[:upper:]' '[:lower:]' < "$work_dir/effective")
    for wanted in "port $port" 'permitrootlogin no' 'passwordauthentication no' 'kbdinteractiveauthentication no'; do
        if ! printf '%s\n' "$effective" | grep -Fxq "$wanted"; then
            restore
            fail "Another SSH setting overrides \"$wanted\". The old settings are back."
        fi
    done

    log "Restarting SSH on port $port."
    if ! restart_ssh || ! is_listening; then
        restore
        restart_ssh || true
        fail "SSH did not start on port $port. The old settings are back."
    fi

    log "Users who can log in: $(printf '%s\n' "$effective" | awk '$1 == "allowusers" { printf "%s%s", sep, $2; sep = " " }')"
    success "SSH uses port $port and accepts keys only."
    warn "Keep this session open. Test from a new terminal: ssh -p $port ${users##* }@SERVER"
}

main "$@"
