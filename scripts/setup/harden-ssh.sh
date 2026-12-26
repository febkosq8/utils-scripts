#!/bin/sh
# Moves SSH to a chosen port and lets only chosen users log in, by default only with a key. Undoes itself if SSH does not come back.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/harden-ssh.sh | sudo sh -s -- --ssh-port <sshPort> --user <userName> [--user <userName>] [--ssh-allow-root-login] [--ssh-allow-password-login] [--ssh-max-login-tries <tryCount>] [--ssh-block-forwarding | --ssh-allow-x11-forwarding] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.7.0'
title='SSH hardening'
repo='https://github.com/febkosq8/utils-scripts'
desc='Moves SSH to a chosen port and lets only chosen users log in, by default only with a key. Undoes itself if SSH does not come back.'
usage='harden-ssh.sh --ssh-port <sshPort> --user <userName> [--user <userName>] [--ssh-allow-root-login] [--ssh-allow-password-login] [--ssh-max-login-tries <tryCount>] [--ssh-block-forwarding | --ssh-allow-x11-forwarding] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

main_config=/etc/ssh/sshd_config
config_dir=/etc/ssh/sshd_config.d
# sshd keeps the first value it reads, so this file must sort before the others.
config_file="$config_dir/00-harden-ssh.conf"
# sshd reads signs such as * ? ! @ in AllowUsers as a pattern, so a name with one of those is refused. A number could be a user ID.
name_pattern='^([0-9.][0-9.-]*)?[A-Za-z_][A-Za-z0-9_.$-]*$'
# What to put back when this ends too early, see undo_settings.
undo=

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
    port_is_open "$port" || case $port_closed_by${port_deny_rule:+-rule} in
        ufw-rule) fail "Your UFW rule '$port_deny_rule' closes port '$port', and it comes before any rule that opens it. To remove it, run: sudo ufw delete $port_deny_rule" ;;
        ufw) fail "The firewall does not allow port '$port'. Run: sudo ufw allow $port/tcp comment '${ufw_mark}SSH over every interface on port $port'" ;;
        *) fail "The firewall does not allow port '$port'. Run: sudo firewall-cmd --permanent --add-port=$port/tcp && sudo firewall-cmd --reload" ;;
    esac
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

# Puts back what $undo names: file for the settings file, restart to restart SSH with it too. Sets $undo_text to what came of it.
# A signal can stop this halfway. $undo is empty only at the end, so on_exit then does it again.
undo_settings() {
    undo_text="The old settings are back."
    restore || undo_text="The old settings could not be put back. Look at '$config_file'."
    [ "$undo" != restart ] || restart_ssh || undo_text="$undo_text SSH did not restart. Look at: systemctl status $service"
    undo=
}

# Usage: undo_fail TEXT.
undo_fail() {
    undo_settings
    fail "$1 $undo_text"
}

# Usage: on_exit EXIT_CODE. Every end of the script comes here, also Ctrl-C, Ctrl-\, a closed terminal and a TERM signal.
on_exit() {
    if [ -n "$undo" ]; then
        # Nothing may stop this now, also not a terminal that takes no more text.
        trap '' HUP INT QUIT TERM
        set +e
        undo_settings
        warn "This ended before SSH was back with the new settings. $undo_text"
    fi
    rm -rf "$work_dir"
    state_end "$1"
}

# Usage: read_settings [OPTION...]. Puts the settings that sshd would use in $effective.
read_settings() {
    show_read sshd -T "$@"
    sshd -T "$@" > "$work_dir/effective" || return 1
    # Some OpenSSH versions print the names with capital letters, and prohibit-password under its old name.
    effective=$(awk '{ $1 = tolower($1); print }' "$work_dir/effective" | sed 's/^permitrootlogin without-password$/permitrootlogin prohibit-password/')
}

# Usage: setting_list NAME. Prints the values of a setting in $effective, one per line.
setting_list() {
    printf '%s\n' "$effective" | awk -v name="$1" '$1 == name { for (i = 2; i <= NF; i++) print $i }'
}

# Usage: refuse_setting NAME TEXT. Stops because of the setting NAME, and says where other files have it.
refuse_setting() {
    places=
    for file in "$main_config" "$config_dir"/*.conf; do
        [ -f "$file" ] && [ "$file" != "$config_file" ] || continue
        for line_number in $(awk -v name="$1" '{ sub(/^[ \t]+/, ""); split($0, word, /[ \t=]+/) } tolower(word[1]) == name { print NR }' "$file"); do
            places="$places${places:+, }line '$line_number' of '$file'"
        done
    done
    undo_fail "$2${places:+ Look at $places.}"
}

# Usage: check_wanted LINE... Stops if sshd would not use one of these settings.
check_wanted() {
    for wanted in "$@"; do
        printf '%s\n' "$effective" | grep -Fxq -e "$wanted" || refuse_setting "${wanted%% *}" "Another SSH setting overrides '$wanted'."
    done
}

# Usage: matches PATTERNS NAME... Succeeds when one of the names matches a pattern, with * and ? as in sshd.
matches() (
    set -f
    patterns=$1
    shift
    for pattern in $patterns; do
        for name in "$@"; do
            # shellcheck disable=SC2254 # It is a pattern.
            case $name in $pattern) exit 0 ;; esac
        done
    done
    exit 1
)

# Lists the users in the AllowUsers lines of other settings files. A line in a Match block of someone else replaces our list for them,
# and "sshd -T" does not show that for the users we ask about.
other_allow_users() {
    for file in "$main_config" "$config_dir"/*.conf; do
        [ ! -f "$file" ] || [ "$file" = "$config_file" ] || awk '
            { sub(/#.*/, ""); gsub(/"/, ""); sub(/^[ \t]+/, ""); count = split($0, word, /[ \t=]+/) }
            tolower(word[1]) == "allowusers" { for (i = 2; i <= count; i++) { sub(/@.*/, "", word[i]); if (word[i] != "") print word[i] } }' "$file"
    done
}

# Usage: can_use_methods KEY_COUNT HAS_PASSWORD. Succeeds when AuthenticationMethods has an entry of which the user can do every part.
# HAS_PASSWORD is 1 when the user can log in with one.
can_use_methods() {
    methods=$(setting_list authenticationmethods)
    case $methods in ''|any) return 0 ;; esac
    for method in $methods; do
        keys_left=$1 method_works=1
        for part in $(printf '%s\n' "$method" | tr ',' ' '); do
            case $part in
                # Twice publickey needs two keys.
                publickey) keys_left=$((keys_left - 1)); [ "$keys_left" -ge 0 ] || method_works=0 ;;
                password) [ "$2" -eq 1 ] || method_works=0 ;;
                *) method_works=0 ;;
            esac
        done
        [ "$method_works" -eq 0 ] || return 0
    done
    return 1
}

# Usage: check_login USER. Stops if sshd would refuse USER, or let in someone who is not in $users.
check_login() {
    # With a user, sshd also reads the Match blocks. The address is one that no real network has.
    read_settings -C "user=$1,host=unknown,addr=192.0.2.1,laddr=192.0.2.2,lport=$port" || undo_fail "Could not read the SSH settings for user '$1'."
    check_wanted 'pubkeyauthentication yes' "passwordauthentication $password_login" 'kbdinteractiveauthentication no'
    [ "$1" != root ] || check_wanted "permitrootlogin $root_login"

    setting_list allowusers | grep -Fxq -e "$1" || refuse_setting allowusers "Another SSH setting, AllowUsers, leaves out user '$1'."
    more_users=$({ setting_list allowusers; other_allow_users; } | sort -u | while read -r name; do case "$users " in *" $name "*) ;; *) printf '%s\n' "$name" ;; esac; done)
    [ -z "$more_users" ] || refuse_setting allowusers "Another SSH setting, AllowUsers, also lets in $(quoted "$more_users")."
    deny_users=$(setting_list denyusers | sed 's/@\*$//')
    ! matches "$(printf '%s\n' "$deny_users" | grep -v @)" "$1" || refuse_setting denyusers "Another SSH setting, DenyUsers, refuses user '$1'."
    # An entry such as name@address refuses the user from some addresses only.
    deny_some=$(printf '%s\n' "$deny_users" | grep @ | while read -r entry; do ! matches "${entry%%@*}" "$1" || printf '%s\n' "$entry"; done)
    [ -z "$deny_some" ] ||
        warn "Another SSH setting, DenyUsers, refuses user '$1' from some addresses: $(quoted "$deny_some"). Make sure that yours is not one of them."

    user_groups=$(id -Gn "$1")
    # shellcheck disable=SC2086 # One word per group.
    ! matches "$(setting_list denygroups)" $user_groups || refuse_setting denygroups "Another SSH setting, DenyGroups, refuses user '$1'."
    allow_groups=$(setting_list allowgroups)
    # shellcheck disable=SC2086 # One word per group.
    [ -z "$allow_groups" ] || matches "$allow_groups" $user_groups ||
        refuse_setting allowgroups "Another SSH setting, AllowGroups, has no group of user '$1'."

    use_password=0
    [ "$allow_password" -eq 0 ] || ! has_password "$1" || use_password=1
    user_home=$(home_of "$1")
    setting_list authorizedkeysfile | sed "s|%h|$user_home|g; s|%u|$1|g; s|%U|$(id -u "$1")|g; s|^[^/]|$user_home/&|" > "$work_dir/key-files"
    key_count=$(while read -r file; do key_lines "$file"; done < "$work_dir/key-files" | awk 'END { print NR }')
    [ "$use_password" -eq 1 ] || [ "$key_count" -gt 0 ] ||
        refuse_setting authorizedkeysfile "Another SSH setting, AuthorizedKeysFile, makes SSH look for the keys of user '$1' in $(quoted "$(cat "$work_dir/key-files")"), and there is none."
    can_use_methods "$key_count" "$use_password" ||
        refuse_setting authenticationmethods "Another SSH setting, AuthenticationMethods, asks user '$1' for more than a login with these settings can give: $(quoted "$methods")."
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
        if ! printf '%s\n' "$user" | LC_ALL=C grep -Eq "$name_pattern"; then
            printf "Not a valid user name: '%s'\n" "$user"
        elif [ "$user" = root ] && [ "$allow_root" != 1 ]; then
            echo "Root login is turned off by this script. Choose another user, or add --ssh-allow-root-login."
        elif ! id "$user" >/dev/null 2>&1; then
            printf "User '%s' does not exist.\n" "$user"
        else
            [ -z "$(login_key_lines "$user")" ] || continue
            keys_file="$(home_of "$user")/.ssh/authorized_keys"
            if [ "$allow_password" != 1 ]; then
                printf "User '%s' has no SSH key in '%s'. Add one first. A key with an end date, or one that only runs a command, does not count.\n" "$user" "$keys_file"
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
            } | LC_ALL=C grep -E "$name_pattern" | awk '$0 != "root" && !seen[$0]++')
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
        case " root$users " in
            *" ${SUDO_USER:-root} "*) ;;
            *) warn "You run this as '$SUDO_USER', who will not be able to log in over SSH after this. To keep that login, run this again with '--user $SUDO_USER' added." ;;
        esac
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
    trap 'on_exit "$?"' 0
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
    # Without this, a pipe that closes, as with "| tee", would end the script at once and skip on_exit.
    trap '' PIPE
    undo='file'
    run install -m 644 "$work_dir/new.conf" "$config_file"

    show_read sshd -t
    sshd -t || undo_fail "SSH did not accept the settings."
    read_settings || undo_fail "Could not read the SSH settings."
    check_wanted "port $port" "permitrootlogin $root_login" "passwordauthentication $password_login" 'kbdinteractiveauthentication no' \
        "disableforwarding $disable_forwarding" "x11forwarding $x11_forwarding" "maxauthtries $max_tries"
    for user in $users; do check_login "$user"; done
    debug "SSH accepts the new settings, no other file overrides them, and they let every chosen user in."

    log "Restarting SSH on port '$port'."
    service_state "$service.service" before
    undo=restart
    if ! restart_ssh || ! is_listening; then
        undo_fail "SSH did not start on port '$port'."
    fi
    undo=
    trap - PIPE
    service_state "$service.service" after

    log "Users who can log in:$users"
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
