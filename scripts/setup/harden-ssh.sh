#!/bin/sh
# Moves SSH to a chosen port and lets only chosen users log in, by default only with a key. Undoes itself if SSH does not come back.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/harden-ssh.sh | sudo sh -s -- --ssh-port <sshPort> --user <userName> [--user <userName>] [--ssh-allow-root-login] [--ssh-allow-password-login] [--ssh-max-login-tries <tryCount>] [--ssh-block-forwarding | --ssh-allow-x11-forwarding] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.6.2'
title='SSH hardening'
repo='https://github.com/febkosq8/utils-scripts'
desc='Moves SSH to a chosen port and lets only chosen users log in, by default only with a key. Undoes itself if SSH does not come back.'
usage='harden-ssh.sh --ssh-port <sshPort> --user <userName> [--user <userName>] [--ssh-allow-root-login] [--ssh-allow-password-login] [--ssh-max-login-tries <tryCount>] [--ssh-block-forwarding | --ssh-allow-x11-forwarding] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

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
    say_as core ERROR "Could not load '$load_name' from GitHub: $1" >&2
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
    load_say INFO "Loading '$#' shared file$load_s from GitHub."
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
    load_say SUCCESS "Loaded '$#' file$load_s in '$(took "$load_t0")'."
}
# <--Febkosq8 loader - end-->

restart_ssh() {
    run systemctl daemon-reload
    if systemctl is-enabled --quiet "$service.socket" 2>/dev/null; then
        debug "'$service.socket' is on, so systemd holds the port for SSH."
        # Here systemd holds the port for SSH. It cannot move while the service runs.
        run systemctl stop "$service.service" && run systemctl restart "$service.socket"
    else
        debug "'$service.socket' is not on, so SSH opens the port itself."
        run systemctl enable --quiet "$service.service" && run systemctl restart "$service.service"
    fi
}

# The comment in the ufw command starts like the ones of firewall.sh, so that script replaces the rule later.
check_firewall() {
    if command -v ufw >/dev/null 2>&1; then
        show_read ufw status
        rules=$(ufw status)
        debug "UFW: $(quoted "$(printf '%s\n' "$rules" | grep '^Status: ')"). Rules that allow port '$port': '$(printf '%s\n' "$rules" | grep -Ec "^$port(/tcp)?[[:space:]].*ALLOW")'."
        if printf '%s\n' "$rules" | grep -q '^Status: active' &&
            ! printf '%s\n' "$rules" | grep -Eq "^$port(/tcp)?[[:space:]].*ALLOW"; then
            fail "The firewall does not allow port '$port'. Run: sudo ufw allow $port/tcp comment '${ufw_mark}SSH over every interface on port $port'"
        fi
    else
        debug "UFW is not installed, so it blocks nothing."
    fi
    if ! command -v firewall-cmd >/dev/null 2>&1 || ! firewall-cmd --quiet --state 2>/dev/null; then
        debug "firewalld is not running, so it blocks nothing."
    elif ! firewall-cmd --quiet --query-port="$port/tcp"; then
        fail "The firewall does not allow port '$port'. Run: sudo firewall-cmd --permanent --add-port=$port/tcp && sudo firewall-cmd --reload"
    else
        debug "firewalld is running and allows port '$port'."
    fi
}

# SELinux, used by Fedora and similar systems, only lets SSH use ports marked for it.
selinux_is_on() {
    command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" = Enforcing ]
}

allow_port_in_selinux() {
    selinux_is_on || return 0
    show_read semanage port -l
    if ! semanage port -l | awk '$1 == "ssh_port_t"' | tr -d ',' | tr ' ' '\n' | grep -Fxq "$port"; then
        run semanage port -a -t ssh_port_t -p tcp "$port" || fail "SELinux did not allow SSH on port '$port'. Choose another port."
        success "SELinux now allows SSH on port '$port'."
    else
        debug "SELinux allows SSH on port '$port' already."
    fi
}

restore() {
    if [ -s "$work_dir/previous.conf" ]; then
        debug "Going back to the settings file from before this run."
        run cp "$work_dir/previous.conf" "$config_file"
    else
        debug "There was no settings file before this run, so the new one is removed."
        run rm -f "$config_file"
    fi
}

is_listening() {
    show_read ss -Hltn "sport = :$port"
    tries=0
    while [ "$tries" -lt 10 ]; do
        if [ -n "$(ss -Hltn "sport = :$port")" ]; then
            debug "A program listens on port '$port'. Looks that found none before that: '$tries'."
            return 0
        fi
        tries=$((tries + 1))
        sleep 1
    done
    debug "Nothing listens on port '$port' after '$tries' looks, one second apart."
    service_state "$service.service" after
    return 1
}

check_port() {
    case $1 in
        '') echo "Give the SSH port. The option is --ssh-port <sshPort>." ;;
        0*|*[!0-9]*|??????*) printf "Not a valid port: '%s'. Use a number from 1 to 65535.\n" "$1" ;;
        *) [ "$1" -le 65535 ] || printf "Not a valid port: '%s'. Use a number from 1 to 65535.\n" "$1" ;;
    esac
}

check_tries() {
    in_range "$1" 1 10 || printf "Not a number of login tries: '%s'. Use a whole number from 1 to 10.\n" "$1"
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
            printf "Not a valid user name: '%s'\n" "$user"
        elif [ "$user" = root ] && [ "$allow_root" != 1 ]; then
            echo "Root login is turned off by this script. Choose another user, or add --ssh-allow-root-login."
        elif ! id "$user" >/dev/null 2>&1; then
            printf "User '%s' does not exist.\n" "$user"
        else
            keys_file="$(getent passwd "$user" | cut -d: -f6)/.ssh/authorized_keys"
            # Cloud images give root keys that only run a command, such as one that says to use another user.
            only_command='^$'
            [ "$user" != root ] || only_command='^[^#]*command="'
            grep -Ev "$only_command" "$keys_file" 2>/dev/null | grep -Eq '^[^#]*(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' && continue
            if [ "$allow_password" != 1 ]; then
                printf "User '%s' has no SSH key in '%s'. Add one first.\n" "$user" "$keys_file"
            else
                ! has_password "$user" || continue
                printf "User '%s' has no password, and no SSH key in '%s'. Add one of them first.\n" "$user" "$keys_file"
            fi
        fi
        return 0
    done
}

# Usage: ssh_setting NAME. Prints the value that SSH has now, from $ssh_now.
ssh_setting() {
    printf '%s\n' "$ssh_now" | awk -v name="$1" '$1 == name { value = $2 } END { print (value == "" ? "unknown" : value) }'
}

# Lists the ports that other SSH settings files set.
other_ports() {
    for file in "$main_config" "$config_dir"/*.conf; do
        [ ! -f "$file" ] || [ "$file" = "$config_file" ] || awk 'tolower($1) == "port" { print $2 }' "$file"
    done | sort -u
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    port=
    users=
    allow_root=
    allow_password=
    max_tries=
    block_forwarding=
    allow_x11=
    while [ $# -gt 0 ]; do
        case $1 in
            --ssh-port) [ $# -ge 2 ] || fail "--ssh-port needs a value."; port=$2; shift 2 ;;
            --user) [ $# -ge 2 ] || fail "--user needs a value."; users="$users $2"; shift 2 ;;
            --ssh-allow-root-login) allow_root=1; shift ;;
            --ssh-allow-password-login) allow_password=1; shift ;;
            --ssh-max-login-tries) [ $# -ge 2 ] || fail "--ssh-max-login-tries needs a value."; max_tries=$2; shift 2 ;;
            --ssh-block-forwarding) block_forwarding=1; shift ;;
            --ssh-allow-x11-forwarding) allow_x11=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    if [ "$machine_ok" -eq 1 ]; then
        machine_sshd
        if [ "$machine_ok" -eq 1 ]; then
            machine_check "does '$main_config' read '$config_dir'"
            if grep -Eiq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$main_config"; then
                machine_passed "'$main_config' includes '$config_dir/*.conf'."
            else
                machine_failed "'$main_config' does not include '$config_dir/*.conf', so the new settings would be ignored."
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
    check_given check_tries "$max_tries"
    [ "$block_forwarding$allow_x11" != 11 ] ||
        fail "--ssh-block-forwarding also blocks X11 forwarding, so it cannot be used with --ssh-allow-x11-forwarding. Leave one of them out."
    # sshd refuses to show its settings without this folder.
    run mkdir -p /run/sshd
    show_read sshd -T
    ssh_now=$(sshd -T 2>/dev/null | tr '[:upper:]' '[:lower:]')
    port_before=$(printf '%s\n' "$ssh_now" | awk '$1 == "port" { print $2 }' | sort -u | paste -sd ' ' -)
    # Root and password logins start at no in the questions, also when they are on. So this line says what is on now.
    ssh_line="SSH now: port '${port_before:-unknown}', root login '$(ssh_setting permitrootlogin)', password login '$(ssh_setting passwordauthentication)'."
    if can_ask; then log "$ssh_line"; else debug "$ssh_line"; fi
    if [ -z "$port" ]; then
        # This script refuses any other port than the one that another settings file sets.
        ports_set=$(other_ports)
        debug "Ports that '$main_config' and other files in '$config_dir' set: $(quoted "$ports_set")."
        port=$(only_one "$ports_set")
        if [ -n "$port" ]; then
            check check_port "$port"
            log "SSH stays on port '$port', as another SSH settings file sets it. To change it, remove the Port line there first."
        else
            port_now=
            ! can_ask || case $port_before in *' '*) ;; *) port_now=$port_before ;; esac
            ask "SSH port to use${port_now:+. Enter keeps the one it uses now}" "$port_now" check_port
            port=$answer
        fi
    else
        from_flag "SSH port" --ssh-port "$port"
    fi
    if [ -n "$allow_password" ]; then
        from_flag "Logins with a password" --ssh-allow-password-login yes
    else
        ask_yes "Allow logins with a password? Anyone who can reach the port can then try passwords" n
        allow_password=$answer
    fi
    if [ -z "$allow_root" ]; then
        # Without a way for root to log in, only a no is possible.
        allow_root=1
        find_problem check_users root
        allow_root=0
        if [ -z "$problem" ]; then
            ask_yes "Let root log in too? Whoever gets in as root controls everything" n
            allow_root=$answer
        elif can_ask; then
            log "Root login stays off. $problem"
        else
            debug "Root login stays off. $problem"
        fi
    else
        check check_users root
        from_flag "Root login" --ssh-allow-root-login yes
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
            # The user who runs this is the one most likely to need it. The users of an earlier run stay ticked.
            users_now=$(sed -n 's/^AllowUsers //p' "$config_file" 2>/dev/null || :)
            ticked="${SUDO_USER:-} $users_now"
            debug "Users with $with, without root: $(quoted "$can_log_in")."
            debug "These start ticked, if they are in that list: the one who called sudo, $(quoted "${SUDO_USER:-}"), and the ones an earlier run let in, $(quoted "$users_now")."
        fi
        answer=$(only_one "$can_log_in")
        # Never lock out the user who runs this without a question. Root has a question of its own.
        if can_ask && [ "${SUDO_USER:-root}" != root ] && ! printf '%s\n' "$can_log_in" | grep -Fxq -e "$SUDO_USER"; then
            answer=
            warn "You run this as '$SUDO_USER', who will not be able to log in over SSH after this, without $with. To keep that login, stop here with Ctrl-C and add one first."
        fi
        if [ -n "$answer" ]; then
            check check_users "$answer"
            log "User '$answer' may log in, as the only one with $with."
        else
            table_rows 'User|ID|Home' "$(printf '%s\n' "$can_log_in" | user_rows)"
            tick "Users who may log in. Only users with $with are listed" "$ticked" "$table_body" check_users "$table_head"
        fi
        users=" $answer"
    else
        from_flag "Users who may log in" --user "${users# }"
    fi
    case "$allow_root$users " in 0*|*' root '*) ;; *) users=" root$users" ;; esac
    # The defaults of the next questions are what an earlier run set.
    tries_now=3 block_now=n x11_now=n
    if can_ask && [ -f "$config_file" ]; then
        tries_now=$(sed -n 's/^MaxAuthTries //p' "$config_file")
        ! grep -q '^DisableForwarding yes' "$config_file" || block_now=y
        ! grep -q '^X11Forwarding yes' "$config_file" || x11_now=y
        debug "An earlier run set in '$config_file': login tries $(quoted "$tries_now"), block forwarding '$block_now', X11 forwarding '$x11_now'. These are the defaults."
    elif can_ask; then
        debug "There is no '$config_file' of an earlier run, so the usual defaults are used."
    fi
    if [ -n "$max_tries" ]; then
        from_flag "Login tries per connection" --ssh-max-login-tries "$max_tries"
    else
        ask "Login tries per connection, from 1 to 10. Each key your SSH program offers counts as one" "${tries_now:-3}" check_tries
        max_tries=$answer
    fi
    # The two cannot go together, so a yes to one answers the other.
    if [ -n "$allow_x11" ]; then
        block_forwarding=0
        from_flag "Block forwarding" --ssh-allow-x11-forwarding no
        from_flag "X11 forwarding" --ssh-allow-x11-forwarding yes
    elif [ -n "$block_forwarding" ]; then
        allow_x11=0
        from_flag "Block forwarding" --ssh-block-forwarding yes
        from_flag "X11 forwarding" --ssh-block-forwarding no
    else
        ask_yes "Block forwarding, such as tunnels? With yes, VS Code Remote and ProxyJump through this server stop working" "$block_now"
        block_forwarding=$answer
        [ "$block_forwarding" -eq 0 ] || allow_x11=0
        [ -n "$allow_x11" ] || { ask_yes "Allow X11 forwarding, to show programs of this server on your own screen?" "$x11_now"; allow_x11=$answer; }
    fi
    disable_forwarding=no x11_forwarding=no
    [ "$block_forwarding" -eq 0 ] || disable_forwarding=yes
    [ "$allow_x11" -eq 0 ] || x11_forwarding=yes
    root_login=no password_login=no
    [ "$allow_root" -eq 0 ] || root_login=prohibit-password
    if [ "$allow_password" -eq 1 ]; then
        password_login=yes
        [ "$allow_root" -eq 0 ] || root_login=yes
    fi
    debug "Port: $port. Users: ${users# }. Root login: $root_login. Password login: $password_login. Login tries: $max_tries. Block forwarding: $disable_forwarding. X11 forwarding: $x11_forwarding."

    check_firewall

    # Debian and Ubuntu call the service ssh. Other systems call it sshd.
    service=sshd
    ! systemctl cat ssh.service >/dev/null 2>&1 || service=ssh

    # Port adds up across files, so a second Port line would keep another port open.
    write_port=1
    for file in "$main_config" "$config_dir"/*.conf; do
        [ -f "$file" ] && [ "$file" != "$config_file" ] || continue
        for other_port in $(awk 'tolower($1) == "port" { print $2 }' "$file"); do
            [ "$other_port" = "$port" ] || fail "'$file' already sets port '$other_port'. Remove that line and run this again."
            write_port=0
            debug "'$file' sets port '$port' already, so the new file has no Port line."
        done
    done
    debug "SSH service: $service. Write Port line: $write_port."

    allow_port_in_selinux

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0
    if [ -f "$config_file" ]; then
        cp "$config_file" "$work_dir/previous.conf"
        debug "The old '$config_file' is kept until SSH is back on port '$port'."
    fi

    log "Writing '$config_file'."
    {
        printf '# Written by harden-ssh.sh. Running it again replaces this file.\n'
        [ "$write_port" -eq 0 ] || printf 'Port %s\n' "$port"
        printf 'PermitRootLogin %s\n' "$root_login"
        printf 'PermitEmptyPasswords no\n'
        printf 'PubkeyAuthentication yes\n'
        printf 'PasswordAuthentication %s\n' "$password_login"
        printf 'KbdInteractiveAuthentication no\n'
        printf 'DisableForwarding %s\n' "$disable_forwarding"
        printf 'X11Forwarding %s\n' "$x11_forwarding"
        printf 'MaxAuthTries %s\n' "$max_tries"
        printf 'AllowUsers%s\n' "$users"
    } > "$work_dir/new.conf"
    run install -m 644 "$work_dir/new.conf" "$config_file"

    show_read sshd -t
    if ! sshd -t; then
        restore
        fail "SSH did not accept the settings. The old settings are back."
    fi
    # Some OpenSSH versions print these names with capital letters.
    show_read sshd -T
    if ! sshd -T > "$work_dir/effective"; then
        restore
        fail "Could not read the SSH settings. The old settings are back."
    fi
    # They also print prohibit-password under its old name.
    effective=$(tr '[:upper:]' '[:lower:]' < "$work_dir/effective" | sed 's/^permitrootlogin without-password$/permitrootlogin prohibit-password/')
    for wanted in "port $port" "permitrootlogin $root_login" "passwordauthentication $password_login" 'kbdinteractiveauthentication no' \
        "disableforwarding $disable_forwarding" "x11forwarding $x11_forwarding" "maxauthtries $max_tries"; do
        if ! printf '%s\n' "$effective" | grep -Fxq "$wanted"; then
            restore
            fail "Another SSH setting overrides '$wanted'. The old settings are back."
        fi
    done
    debug "SSH accepts the new settings, and no other file overrides them."

    log "Restarting SSH on port '$port'."
    service_state "$service.service" before
    if ! restart_ssh || ! is_listening; then
        restore
        restart_ssh || true
        fail "SSH did not start on port '$port'. The old settings are back."
    fi
    service_state "$service.service" after

    log "Users who can log in: $(printf '%s\n' "$effective" | awk '$1 == "allowusers" { printf "%s%s", sep, $2; sep = " " }')"
    if [ "$allow_password" -eq 1 ]; then
        success "SSH uses port '$port' and accepts keys and passwords."
        warn "Password login is on. Anyone who can reach port '$port' can try passwords."
    else
        success "SSH uses port '$port' and accepts keys only."
    fi
    debug "SSH port before this: $(quoted "$port_before"). Now: '$port'."
    if [ "$port_before" != "$port" ] && { command -v ufw || command -v fail2ban-client; } >/dev/null 2>&1; then
        warn_alone "The SSH port changed. If you use firewall.sh or fail2ban.sh, run them again."
    fi
    warn_alone "Keep this session open. Test from a new terminal: ssh -p $port ${users##* }@<address>"
}

main "$@"
