#!/bin/sh
# Moves SSH to a chosen port and lets only chosen users log in, by default only with a key. Undoes itself if SSH does not come back.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/harden-ssh.sh | sudo sh -s -- --ssh-port <sshPort> --user <userName> [--user <userName>] [--ssh-allow-root-login] [--ssh-allow-password-login] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.4.0'
title='SSH hardening'
repo='https://github.com/febkosq8/utils-scripts'
desc='Moves SSH to a chosen port and lets only chosen users log in, by default only with a key. Undoes itself if SSH does not come back.'
usage='harden-ssh.sh --ssh-port <sshPort> --user <userName> [--user <userName>] [--ssh-allow-root-login] [--ssh-allow-password-login] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

main_config=/etc/ssh/sshd_config
config_dir=/etc/ssh/sshd_config.d
# sshd keeps the first value it reads, so this file must sort before the others.
config_file="$config_dir/00-harden-ssh.conf"

# The name in the log lines and of the state file.
state_script='harden-ssh'

# <--Febkosq8 loader - start-->
# The same block in every setup script. It loads the shared code from GitHub, as there may be no copy on this machine.

# Prints the time in UTC, such as 25-Dec-2026 17:05:04 UTC, with the month always in English.
utc_time() {
    LC_ALL=C date -u '+%d-%b-%Y %H:%M:%S UTC'
}

# Usage: say_as TAG LEVEL TEXT. Prints one log line.
say_as() {
    printf '[%s] [%s] [%s] %s\n' "$(utc_time)" "$2" "$1" "$3"
}

# Usage: load_say LEVEL TEXT. Prints a line and keeps it for the state file, which does not exist yet.
load_say() {
    load_line=$(say_as core "$1" "$2")
    printf '%s\n' "$load_line"
    load_lines="$load_lines$load_line
"
}

load_fail() {
    say_as core ERROR "Could not load $load_name from GitHub: $1" >&2
    exit 1
}

# Usage: load_shared FILE... Stops the script when a file cannot be loaded whole.
load_shared() {
    load_t0=$(date +%s)
    load_name=$1
    load_s=s
    [ $# -gt 1 ] || load_s=
    load_at=0
    load_lines=
    shared_files=
    load_say INFO "Loading $# shared file$load_s from GitHub."
    command -v curl >/dev/null 2>&1 || load_fail "curl is not installed."
    # Only this user can write to the new folder, so no one can swap a file.
    load_dir=$(mktemp -d 2>/dev/null) || load_fail "a temporary folder could not be made."
    trap 'rm -rf "$load_dir"' 0
    trap 'exit 1' HUP INT TERM
    for load_name in "$@"; do
        load_at=$((load_at + 1))
        # The script itself can come in through stdin, so curl must not read that.
        load_error=$(curl -q -fsS --proto '=https' --connect-timeout 10 --max-time 30 -o "$load_dir/$load_name" \
            "https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/shared/$load_name" 2>&1 </dev/null) ||
            load_fail "$(printf '%s\n' "${load_error:-curl failed.}" | head -n 1)"
        [ "$(tail -n 1 "$load_dir/$load_name" 2>/dev/null)" = "# <--Febkosq8 $load_name - end-->" ] ||
            load_fail "the file is not complete."
        load_version=$(sed -n 's/^# Version: //p' "$load_dir/$load_name")
        # shellcheck disable=SC1090 # It was just downloaded.
        . "$load_dir/$load_name"
        shared_files="$shared_files${shared_files:+, }$load_name $load_version"
        load_say INFO "$load_at of $#: $load_name $load_version"
    done
    rm -rf "$load_dir"
    trap - 0 HUP INT TERM
    load_say SUCCESS "Loaded $# file$load_s in $(took "$load_t0")."
}
# <--Febkosq8 loader - end-->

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
selinux_is_on() {
    command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" = Enforcing ]
}

allow_port_in_selinux() {
    selinux_is_on || return 0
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

check_port() {
    case $1 in
        '') echo "Give the SSH port. The option is --ssh-port <sshPort>." ;;
        0*|*[!0-9]*|??????*) printf 'Not a valid port: %s. Use a number from 1 to 65535.\n' "$1" ;;
        *) [ "$1" -le 65535 ] || printf 'Not a valid port: %s. Use a number from 1 to 65535.\n' "$1" ;;
    esac
}

# Usage: has_password USER. Not for a locked or an empty password.
has_password() {
    passwd -S "$1" 2>/dev/null | awk '$2 ~ /^PS?$/ { found = 1 } END { exit !found }'
}

# Usage: check_users NAMES. Stops here if someone would be locked out.
check_users() {
    set -f
    [ -n "$1" ] || echo "Choose at least one user who may log in. The option is --user <userName>."
    for user in $1; do
        if ! printf '%s\n' "$user" | grep -Eq '^[a-z_][a-z0-9_-]*$'; then
            printf 'Not a valid user name: %s\n' "$user"
        elif [ "$user" = root ] && [ "$allow_root" != 1 ]; then
            echo "Root login is turned off by this script. Choose another user, or add --ssh-allow-root-login."
        elif ! id "$user" >/dev/null 2>&1; then
            printf 'User %s does not exist.\n' "$user"
        else
            keys_file="$(getent passwd "$user" | cut -d: -f6)/.ssh/authorized_keys"
            # Cloud images give root keys that only run a command, such as one that says to use another user.
            only_command='^$'
            [ "$user" != root ] || only_command='^[^#]*command="'
            grep -Ev "$only_command" "$keys_file" 2>/dev/null | grep -Eq '^[^#]*(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' && continue
            if [ "$allow_password" != 1 ]; then
                printf 'User %s has no SSH key in %s. Add one first.\n' "$user" "$keys_file"
            else
                ! has_password "$user" || continue
                printf 'User %s has no password, and no SSH key in %s. Add one of them first.\n' "$user" "$keys_file"
            fi
        fi
        return 0
    done
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    port=
    users=
    allow_root=
    allow_password=
    while [ $# -gt 0 ]; do
        case $1 in
            --ssh-port) [ $# -ge 2 ] || fail "--ssh-port needs a value."; port=$2; shift 2 ;;
            --user) [ $# -ge 2 ] || fail "--user needs a value."; users="$users $2"; shift 2 ;;
            --ssh-allow-root-login) allow_root=1; shift ;;
            --ssh-allow-password-login) allow_password=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: $1. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    if [ "$machine_ok" -eq 1 ]; then
        machine_sshd
        if [ "$machine_ok" -eq 1 ]; then
            machine_check "does $main_config read $config_dir"
            if grep -Eiq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$main_config"; then
                machine_passed "$main_config includes $config_dir/*.conf."
            else
                machine_failed "$main_config does not include $config_dir/*.conf, so the new settings would be ignored."
            fi
        fi
        machine_check "can the SSH port change under SELinux"
        if ! selinux_is_on; then
            machine_passed "SELinux does not limit the SSH port."
        elif command -v semanage >/dev/null 2>&1; then
            machine_passed "SELinux is on, and the semanage tool is there."
        else
            machine_failed "SELinux needs the semanage tool. Run: sudo dnf install policycoreutils-python-utils"
        fi
    fi
    machine_end

    check_given check_port "$port"
    check_given check_users "${users# }"
    [ -n "$port" ] || { ask "SSH port to use" '' check_port; port=$answer; }
    [ -n "$allow_password" ] || { ask_yes "Allow logins with a password? Anyone who can reach the port can then try passwords" n; allow_password=$answer; }
    if [ -z "$allow_root" ]; then
        while :; do
            ask_yes "Let root log in?" n
            allow_root=$answer
            [ "$allow_root" -eq 1 ] || break
            find_problem check_users root
            [ -n "$problem" ] || break
            say ERROR "$problem" >&2
        done
    elif [ "$allow_root" -eq 1 ]; then
        check check_users root
    fi
    if [ -z "$users" ]; then
        ticked=
        can_log_in=
        with='an SSH key'
        [ "$allow_password" -eq 0 ] || with='an SSH key or a password'
        if can_ask; then
            can_log_in=$({
                key_users
                [ "$allow_password" -eq 0 ] || getent passwd | cut -d: -f1 | while read -r name; do ! has_password "$name" || printf '%s\n' "$name"; done
            } | awk '$0 != "root" && !seen[$0]++')
            [ -n "$can_log_in" ] || fail "No user has $with yet. Run create-user.sh first."
            # The user who runs this is the one most likely to need it.
            ticked=${SUDO_USER:-}
        fi
        tick "Users who may log in. Only users with $with are listed" "$ticked" "$can_log_in" check_users
        users=" $answer"
    fi
    case "$allow_root$users " in 0*|*' root '*) ;; *) users=" root$users" ;; esac
    root_login=no password_login=no
    [ "$allow_root" -eq 0 ] || root_login=prohibit-password
    if [ "$allow_password" -eq 1 ]; then
        password_login=yes
        [ "$allow_root" -eq 0 ] || root_login=yes
    fi
    debug "Port: $port. Users: ${users# }. Root login: $root_login. Password login: $password_login."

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
        printf 'PermitRootLogin %s\n' "$root_login"
        printf 'PermitEmptyPasswords no\n'
        printf 'PubkeyAuthentication yes\n'
        printf 'PasswordAuthentication %s\n' "$password_login"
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
    # They also print prohibit-password under its old name.
    effective=$(tr '[:upper:]' '[:lower:]' < "$work_dir/effective" | sed 's/^permitrootlogin without-password$/permitrootlogin prohibit-password/')
    for wanted in "port $port" "permitrootlogin $root_login" "passwordauthentication $password_login" 'kbdinteractiveauthentication no'; do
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
    if [ "$allow_password" -eq 1 ]; then
        success "SSH uses port $port and accepts keys and passwords."
        warn "Password login is on. Anyone who can reach port $port can try passwords."
    else
        success "SSH uses port $port and accepts keys only."
    fi
    warn "Keep this session open. Test from a new terminal: ssh -p $port ${users##* }@<address>"
}

main "$@"
