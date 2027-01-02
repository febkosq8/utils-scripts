#!/bin/sh
# Moves SSH to a chosen port and lets only chosen users log in, by default only with a key. Undoes itself if SSH does not come back.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/harden-ssh.sh | sudo sh -s -- [--ssh-port <sshPort>] [--user <userName> ...] [--ssh-allow-root-login] [--ssh-allow-password-login] [--ssh-max-login-tries <tryCount>] [--ssh-block-forwarding | --ssh-allow-x11-forwarding] [--ssh-reset-config] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.10.3'
title='SSH hardening'
repo='https://github.com/febkosq8/utils-scripts'
desc='Moves SSH to a chosen port and lets only chosen users log in, by default only with a key. Undoes itself if SSH does not come back.'
usage='harden-ssh.sh [--ssh-port <sshPort>] [--user <userName> ...] [--ssh-allow-root-login] [--ssh-allow-password-login] [--ssh-max-login-tries <tryCount>] [--ssh-block-forwarding | --ssh-allow-x11-forwarding] [--ssh-reset-config] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

main_config=/etc/ssh/sshd_config
config_dir=/etc/ssh/sshd_config.d
# sshd keeps the first value it reads, so this file must sort before the others.
config_file="$config_dir/00-harden-ssh.conf"
# sshd reads signs such as * ? ! @ in AllowUsers as a pattern, so a name with one of those is refused. A number could be a user ID.
name_pattern='^([0-9.][0-9.-]*)?[A-Za-z_][A-Za-z0-9_.$-]*$'
# A line of $main_config with one of these can clash, in lower case: what this script writes, what check_login looks at, and what can
# bring in any setting. challengeresponseauthentication is the old name of kbdinteractiveauthentication.
clash_names="port permitrootlogin permitemptypasswords pubkeyauthentication passwordauthentication kbdinteractiveauthentication \
challengeresponseauthentication disableforwarding x11forwarding maxauthtries allowusers \
denyusers allowgroups denygroups authenticationmethods authorizedkeysfile match include"
# The $main_config that came with this system, see find_default_config. Empty when there is none.
default_config=
# 1 when this run puts that one back, see plan_reset. The old one is then saved as $backup.
reset_config=0
backup=
# What to put back when this ends too early, see undo_settings.
undo=
# 1 from when this run adds the port to SELinux, see undo_selinux.
selinux_undo=
# 1 from when this run turns the SSH socket off, see restart_ssh.
socket_off=0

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
        load_error=$(curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 10 --max-time 30 -o "$load_dir/$load_name" \
            "https://github.com/febkosq8/utils-scripts/releases/latest/download/$load_name" 2>&1 </dev/null) ||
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

# Usage: socket_uses_port PORT. Succeeds when systemd listens on PORT for SSH, on any address, or does not say where it listens.
# A line is such as "Listen=[::]:22 (Stream)", "Listen=192.0.2.1:22 (Stream)" or "Listen=[fe80::1]:22%eth0 (Stream)".
socket_uses_port() {
    show_read systemctl show -p Listen "$service.socket"
    socket_follows=0
    ! socket_has_port "$1" || socket_follows=1
    debug "'$service.socket' listens on: $(quoted "$socket_listens")."
    [ "$socket_follows" -eq 1 ]
}

# The same, without lines in the log.
socket_has_port() {
    socket_listens=$(systemctl show -p Listen "$service.socket" 2>/dev/null | sed -n 's/^Listen=\(.\)/\1/p')
    [ -n "$socket_listens" ] || return 0
    printf '%s\n' "$socket_listens" | grep -Eq "^(\[[^] ]*\]|[0-9.]+):$1(%[^ ]*)? \(Stream\)"
}

# Undoes what restart_ssh did to turn the socket off. It can run twice, see undo_settings.
turn_socket_on_again() {
    debug "This run turned '$service.socket' off, so it goes on again."
    socket_failed=0
    run systemctl enable --quiet "$service.socket" || socket_failed=1
    [ "$service_at_boot" -eq 1 ] || run systemctl disable --quiet "$service.service" || socket_failed=1
    if [ "$socket_ran" -eq 1 ]; then
        run systemctl stop "$service.service" || :
        run systemctl restart "$service.socket" && return "$socket_failed"
        # Better a service that is not as before than no SSH at all.
        socket_failed=1
    fi
    run systemctl restart "$service.service" && return "$socket_failed"
}

# Usage: restart_ssh [PORT]. With PORT, a socket that does not listen there is turned off. Without it, all goes back to how it was.
restart_ssh() {
    run systemctl daemon-reload
    if [ "$socket_off" -eq 1 ]; then
        turn_socket_on_again
        return
    fi
    if systemctl is-enabled --quiet "$service.socket" 2>/dev/null; then
        debug "'$service.socket' is on, so systemd holds the port for SSH."
        if [ $# -eq 0 ] || socket_uses_port "$1"; then
            # It cannot move while the service runs.
            run systemctl stop "$service.service" && run systemctl restart "$service.socket"
            return
        fi
        # Ubuntu gives the socket the port of the SSH settings. Other systems, such as Debian, do not.
        log "'$service.socket' does not follow the SSH settings to port '$1', so it goes off, and SSH opens the port itself, also at boot."
        service_at_boot=0 socket_ran=0
        ! systemctl is-enabled --quiet "$service.service" 2>/dev/null || service_at_boot=1
        ! systemctl is-active --quiet "$service.socket" 2>/dev/null || socket_ran=1
        debug "Before this, '$service.service' at boot: '$service_at_boot'. '$service.socket' running: '$socket_ran'."
        socket_off=1
        run systemctl disable --quiet --now "$service.socket" || return
    else
        debug "'$service.socket' is not on, so SSH opens the port itself."
    fi
    run systemctl enable --quiet "$service.service" && run systemctl restart "$service.service"
}

# The comment in the ufw command starts like the ones of firewall.sh, so that script replaces the rule later.
check_firewall() {
    port_is_open "$port" || case $port_closed_by${port_deny_rule:+-rule} in
        ufw-rule) fail "Your UFW rule '$port_deny_rule' closes port '$port', and it comes before any rule that opens it. To remove it, run: sudo ufw delete $port_deny_rule" ;;
        ufw) fail "The firewall does not allow port '$port'. Run: sudo ufw allow $port/tcp comment '${fus_mark}SSH over every interface on port $port'" ;;
        *) fail "The firewall does not allow port '$port'. Run: sudo firewall-cmd --permanent --add-port=$port/tcp && sudo firewall-cmd --reload" ;;
    esac
}

# SELinux, used by Fedora and similar systems, only lets SSH use ports marked for it.
selinux_is_on() {
    command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" = Enforcing ]
}

port_in_selinux() {
    semanage port -l | awk '$1 == "ssh_port_t"' | tr -d ',' | tr ' ' '\n' | grep -Fxq "$port"
}

# Takes the port out again, when this run added it. undo_settings calls it after the old settings are back, as SSH needs the port until then.
undo_selinux() {
    [ -n "$selinux_undo" ] && port_in_selinux || return 0
    run semanage port -d -t ssh_port_t -p tcp "$port" || warn "SELinux still allows SSH on port '$port'."
}

# Call it when $undo is set, so that every end from here on takes the port out again.
allow_port_in_selinux() {
    selinux_is_on || return 0
    show_read semanage port -l
    if ! port_in_selinux; then
        selinux_undo=1
        run semanage port -a -t ssh_port_t -p tcp "$port" || undo_fail "SELinux did not allow SSH on port '$port'. Choose another port."
        success "SELinux now allows SSH on port '$port'."
    else
        debug "SELinux allows SSH on port '$port' already."
    fi
}

# Usage: reads_config_dir FILE. Succeeds when FILE includes the files in $config_dir.
reads_config_dir() {
    grep -Eiq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$1"
}

# Debian and Ubuntu keep the default file in the first place, and Arch in the second. Fedora and RHEL keep none.
# One that does not include $config_dir is of no use, as SSH would then ignore the new settings.
find_default_config() {
    for file in /usr/share/openssh/sshd_config /usr/share/factory/etc/ssh/sshd_config; do
        [ -f "$file" ] && reads_config_dir "$file" || continue
        default_config=$file
        break
    done
    debug "Default '$main_config' of this system: $(quoted "$default_config")."
}

# Prints a row for each line of $main_config that the default file does not have: the line number, the setting and a note, with tabs
# between them. The note starts with "Can clash" when the line can get in the way. The Include of $config_dir has a row when it is
# missing, or when a setting comes before it, as sshd keeps the first value it reads.
config_rows() {
    awk -v OFS='\t' -v default_file="${default_config:-/dev/null}" -v clash_names="$clash_names" \
        -v include_line="Include $config_dir/*.conf" '
        BEGIN {
            count = split(clash_names, list, " ")
            for (i = 1; i <= count; i++) clashes[list[i]] = 1
            harmless = "Is lost with a reset"
            # Fedora and RHEL have no default file to compare with, and this line in the one they use.
            if (default_file == "/dev/null") { harmless = "Can stay"; is_default["authorizedkeysfile .ssh/authorized_keys"] = 1 }
        }
        { gsub(/[ \t\r]+/, " "); gsub(/^ | $/, "") }
        $0 == "" || /^#/ { next }
        {
            name = value = $0
            sub(/[ =].*/, "", name)
            name = tolower(name)
            sub(/^[^ =]*[ =]*/, "", value)
            setting = name " " value
        }
        FILENAME == default_file { is_default[setting] = 1; next }
        { settings++ }
        index(setting, "include " substr(include_line, 9)) == 1 {
            if (!included && settings > 1) print FNR, $0, "Can clash, not at the top"
            included = 1
            next
        }
        !(setting in is_default) { print FNR, $0, (name in clashes ? "Can clash" : harmless) }
        END { if (!included) print "-", include_line, "Can clash, is missing" }' "${default_config:-/dev/null}" "$main_config"
}

# Shows $rows, which are from config_rows, as a table. Not while kept answers are given again.
show_config_rows() {
    [ -z "$say_off" ] || return 0
    if [ -n "$default_config" ]; then
        log "These lines of '$main_config' are not in the default file of this system:"
    else
        log "These lines of '$main_config' are your own settings, or can clash with the ones of this script:"
    fi
    table_rows 'Line|Setting|Note' "$rows"
    list_head=$table_head tick_entries=$table_body tick_side=0
    tick_look
    gap
    table_fit 0 | sed "s/^#\(.*\)/$color_bold$color_magenta\1$color_off/; s/^[=+]//"
    line_before='' file_gap=''
    gap
}

# Usage: reset_hint LINE_NUMBER. Prints a sentence about --ssh-reset-config when a reset takes this line of $main_config away, or the
# reason that it counts. Also for - as the number, when the Include is missing.
reset_hint() {
    [ -n "$default_config" ] || return 0
    config_rows | awk -F '\t' -v line_number="$1" '
        $3 ~ /^Can clash/ && ($1 == line_number || $3 ~ /not at the top/) { found = 1 }
        END { exit !found }' || return 0
    printf " Or run this again with --ssh-reset-config, which puts the default '%s' of this system back and saves a copy of yours." "$main_config"
}

# Looks for lines of $main_config that can clash, and sets $reset_config to 1 when the default file must come back. It changes nothing.
plan_reset() {
    rows=$(config_rows)
    clash_rows=$(printf '%s\n' "$rows" | awk -F '\t' '$3 ~ /^Can clash/')
    if [ "$reset_given" -eq 1 ]; then
        if cmp -s "$default_config" "$main_config"; then
            log "'$main_config' is the default file of this system already, so there is nothing to reset."
            return 0
        fi
    elif [ -z "$clash_rows" ]; then
        debug "'$main_config' has no line of its own that can clash."
        return 0
    elif ! can_ask; then
        debug "Lines of '$main_config' that can clash: $(quoted "$clash_rows"). They stay, as this run asks nothing and has no --ssh-reset-config."
        return 0
    fi
    [ -z "$rows" ] || show_config_rows
    if [ -z "$default_config" ]; then
        by_hand=$(printf '%s\n' "$clash_rows" | awk -F '\t' '
            $3 ~ /not at the top/ { move = " Move line \047" $1 "\047 to the top of the file."; next }
            { lines = lines (lines == "" ? "" : ", ") "\047" $1 "\047" }
            END { print (lines == "" ? "" : " Remove these lines by hand: " lines ".") move }')
        warn "This system keeps no default '$main_config', so this script cannot put it back. If it stops because of the lines above, change them and run it again.$by_hand"
        return 0
    fi
    # The name is in the question, so it is made here, and only once.
    backup=${backup:-$main_config.$(state_stamp).bak}
    if [ "$reset_given" -eq 1 ]; then
        reset_config=1
        from_flag "Put the default '$main_config' back" --ssh-reset-config yes
    else
        ask_show=show_config_rows
        ask_yes "Put the default '$main_config' of this system back first? All lines above are then gone, and your file is saved as '$backup'" n
        reset_config=$answer
    fi
    [ "$reset_config" -eq 1 ] || return 0
    listen_lines=$(printf '%s\n' "$rows" | awk -F '\t' 'tolower($2) ~ /^listenaddress[ =]/ { print $2 }')
    [ -z "$listen_lines" ] ||
        warn "The reset drops $(quoted "$listen_lines") from '$main_config'. SSH may then listen on every address of this machine."
    address_limits=$(allow_entries_in "$main_config" | awk '/@/')
    [ -z "$address_limits" ] ||
        warn "The address limit in your AllowUsers line is not kept: $(quoted "$address_limits"). Users who may log in can then do so from every address."
}

# Puts back both files, also when one of them fails. With -p they get their old owner and mode too.
restore() {
    restore_failed=0
    if [ "$reset_config" -eq 1 ]; then
        debug "Going back to the '$main_config' from before this run."
        run cp -p "$work_dir/previous-main.conf" "$main_config" || restore_failed=1
    fi
    if [ -s "$work_dir/previous.conf" ]; then
        debug "Going back to the settings file from before this run."
        run cp -p "$work_dir/previous.conf" "$config_file" || restore_failed=1
    else
        debug "There was no settings file before this run, so the new one is removed."
        run rm -f "$config_file" || restore_failed=1
    fi
    return "$restore_failed"
}

# Puts back what $undo names: file for the settings files, restart to restart SSH with them too. Sets $undo_text to what came of it.
# A signal can stop this halfway. $undo is empty only at the end, so on_exit then does it again.
undo_settings() {
    undo_text="The old settings are back."
    restore && undo_selinux || {
        undo_text="The old settings could not be put back. Look at '$config_file'."
        [ "$reset_config" -eq 0 ] || undo_text="$undo_text Look at '$main_config' too. Your old one is saved as '$backup'."
    }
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
    hint=
    for file in "$main_config" "$config_dir"/*.conf; do
        [ -f "$file" ] && [ "$file" != "$config_file" ] || continue
        for line_number in $(awk -v name="$1" '{ sub(/^[ \t]+/, ""); split($0, word, /[ \t=]+/) } tolower(word[1]) == name { print NR }' "$file"); do
            places="$places${places:+, }line '$line_number' of '$file'"
            [ "$file" != "$main_config" ] || [ -n "$hint" ] || hint=$(reset_hint "$line_number")
        done
    done
    undo_fail "$2${places:+ Look at $places.}$hint"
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

# Usage: allow_entries_in FILE. Lists what is in its AllowUsers lines. An entry such as name@address lets the user in from there only.
allow_entries_in() {
    awk '
        { sub(/#.*/, ""); gsub(/"/, ""); sub(/^[ \t]+/, ""); count = split($0, word, /[ \t=]+/) }
        tolower(word[1]) == "allowusers" { for (i = 2; i <= count; i++) if (word[i] != "") print word[i] }' "$1"
}

# Usage: allow_users_in FILE. The same with only the user names.
allow_users_in() {
    allow_entries_in "$1" | sed 's/@.*//; /^$/d'
}

# Lists the users in the AllowUsers lines of other settings files. A line in a Match block of someone else replaces our list for them,
# and "sshd -T" does not show that for the users we ask about.
other_allow_users() {
    for file in "$main_config" "$config_dir"/*.conf; do
        [ ! -f "$file" ] || [ "$file" = "$config_file" ] || allow_users_in "$file"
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

# Sets $port_rows to a row for each address where a program listens on $port: ssh or other, the address, and the name of the program, with
# tabs between them. ssh is the SSH service itself, or systemd when it holds the port for the socket of SSH. $socket_holds is then 1.
find_listeners() {
    ssh_pid=$(systemctl show -p MainPID "$service.service" 2>/dev/null | sed -n 's/^MainPID=\([1-9]\)/\1/p')
    socket_holds=0
    ! systemctl is-active --quiet "$service.socket" 2>/dev/null || ! socket_has_port "$port" || socket_holds=1
    port_rows=$(ss -Hltnp "sport = :$port" | awk -v ssh_pid="$ssh_pid" -v socket_holds="$socket_holds" -v OFS='\t' '
        {
            sub(/:[0-9]+$/, "", $4)
            sub(/%[^]]*/, "", $4)
            is_ssh = (ssh_pid != "" && index($0, "pid=" ssh_pid ",")) || (socket_holds && index($0, "pid=1,"))
            print (is_ssh ? "ssh" : "other"), $4, (match($0, /\(\("[^"]*"/) ? substr($0, RSTART + 3, RLENGTH - 4) : "unknown")
        }')
}

# Stops when another program has $port and SSH does not listen there. SSH would then open the port on the other addresses only, or not at
# all. When SSH listens there already, the two share the port by address, and is_listening looks at the result.
check_port_free() {
    show_read ss -Hltnp "sport = :$port"
    find_listeners
    debug "Programs on port '$port' now: $(quoted "$(printf '%s\n' "$port_rows" | tr '\t' ' ')")."
    case $port_rows in ''|ssh*|*"$back_nl"ssh*) return 0 ;; esac
    other_program=$(printf '%s\n' "$port_rows" | head -n 1 | cut -f 3)
    fail "Another program uses port '$port' already: '$other_program', on '$(printf '%s\n' "$port_rows" | cut -f 2 | paste -sd ' ' -)'. Nothing was changed. Choose another port with --ssh-port <sshPort>, or stop that program first."
}

# Prints the addresses where SSH should listen on $port and does not. The socket of SSH only starts when systemd has all of its addresses.
find_missing() {
    ssh_addresses=$(printf '%s\n' "$port_rows" | awk -F '\t' '$1 == "ssh" { print $2 }')
    [ -n "$ssh_addresses" ] || { echo 'every address'; return 0; }
    [ "$socket_holds" -eq 0 ] || return 0
    machine_addresses=$(ip -o addr show | awk '{ sub(/\/.*/, "", $4); print $4 }')
    setting_list listenaddress | sed -n "s/%[^]]*//; s/:$port\$//p" | while read -r address; do
        case $address in
            0.0.0.0) ;;
            # A kernel without IPv6 does not have this file.
            '[::]') [ -e /proc/net/if_inet6 ] || continue ;;
            # SSH also starts without an address that this machine does not have now, such as one of a VPN that is off.
            *) printf '%s\n' "$machine_addresses" | grep -Fxq -e "$(printf '%s\n' "$address" | tr -d '[]')" || continue ;;
        esac
        printf '%s\n' "$ssh_addresses" | grep -Fxq -e "$address" || printf '%s\n' "$address"
    done
}

# Waits until SSH listens on $port everywhere it should. If it does not, $missing has the addresses.
is_listening() {
    show_read ss -Hltnp "sport = :$port"
    tries=0
    while [ "$tries" -lt 10 ]; do
        find_listeners
        missing=$(find_missing)
        if [ -z "$missing" ]; then
            debug "SSH listens on port '$port' everywhere it should. Looks that missed an address before that: '$tries'."
            return 0
        fi
        tries=$((tries + 1))
        sleep 1
    done
    debug "SSH does not listen on port '$port' on $(quoted "$missing") after '$tries' looks, one second apart. There now: $(quoted "$(printf '%s\n' "$port_rows" | tr '\t' ' ')")."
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
    [ -n "$1" ] || echo "Choose at least one user who may log in. The option is --user <userName>. Repeat it for more users."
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

# Usage: has_line FILE NAME VALUE. Succeeds when FILE sets NAME to VALUE, both in lower case, for everyone and not in a Match block.
has_line() {
    awk -v setting="$2 $3" '
        { sub(/#.*/, ""); gsub(/"/, ""); gsub(/[ \t\r=]+/, " "); gsub(/^ | $/, ""); $0 = tolower($0) }
        /^match / { in_match = $0 != "match all" }
        !in_match && $0 == setting { found = 1 }
        END { exit !found }' "$1"
}

# Usage: set_on_purpose NAME. Succeeds when a line that did not come with this system sets NAME to the value that SSH has now.
# shortcut: a file that $main_config includes from another folder is not read. Follow each Include if someone needs it.
set_on_purpose() {
    value_now=$(ssh_setting "$1")
    for file in "$main_config" "$config_dir"/*.conf; do
        [ -f "$file" ] && has_line "$file" "$1" "$value_now" || continue
        case $file:$default_config in
            # RHEL-like systems have this line in a file of their own, and other ones without a default file in $main_config.
            "$main_config:"|*/50-redhat.conf:*) [ "$1 $value_now" != 'x11forwarding yes' ] || continue ;;
            "$main_config:"*) ! has_line "$default_config" "$1" "$value_now" || continue ;;
        esac
        debug "SSH now: $1 '$value_now', set in '$file'. This is the default."
        return 0
    done
    debug "SSH now: $1 '$value_now'. No line of your own sets that, so the usual default is used."
    return 1
}

# Lists the users that AllowUsers names now, without root. An entry with * or ? stands for every user that fits.
allowed_now() {
    printf '%s\n' "$allow_names" |
        while read -r entry; do
            case $entry in
                *[*?]*) { printf '%s\n' "$can_log_in"; login_users; } | while read -r name; do ! matches "$entry" "$name" || printf '%s\n' "$name"; done ;;
                *) printf '%s\n' "$entry" ;;
            esac
        done | awk '$0 != "" && $0 != "root" && !seen[$0]++'
}

# Usage: refusals_in FILE. Lists whom its DenyUsers, DenyGroups and AllowGroups lines refuse: "user NAME" for a plain name in DenyUsers,
# and "line TEXT" for a line with anything else, such as an address, a pattern or a group, or one in a Match block.
refusals_in() {
    awk -v file="$1" '
        { sub(/#.*/, ""); gsub(/"/, ""); gsub(/[ \t\r=]+/, " "); gsub(/^ | $/, ""); count = split($0, word, " "); name = tolower(word[1]) }
        name == "match" { in_match = tolower($0) != "match all" }
        name ~ /^(denyusers|denygroups|allowgroups)$/ {
            other = 0
            for (i = 2; i <= count; i++)
                if (name == "denyusers" && !in_match && word[i] ~ /^[A-Za-z0-9_.$-]+$/) print "user " word[i]
                else other = 1
            if (other) print "line \047" $0 "\047 (line \047" FNR "\047 of \047" file "\047)"
        }' "$1"
}

# Usage: can_log_in_now USER. Only a warning depends on it, so it says yes when it cannot tell, such as for a user without a key.
can_log_in_now() {
    [ -z "$allow_names" ] || matches "$allow_names" "$1" || return 1
    ! matches "$(setting_list denyusers | grep -v @)" "$1" || return 1
    [ "$1" = root ] || return 0
    case $(ssh_setting permitrootlogin) in
        no|forced-commands-only) return 1 ;;
        yes) case $(ssh_setting passwordauthentication)$(ssh_setting kbdinteractiveauthentication) in *yes*) ! has_password root || return 0 ;; esac ;;
    esac
    [ -n "$(login_key_lines root)" ]
}

# Lists the ports that other SSH settings files set. $main_file is the default file when that comes back.
other_ports() {
    for file in "$main_file" "$config_dir"/*.conf; do
        [ ! -f "$file" ] || [ "$file" = "$config_file" ] || awk 'tolower($1) == "port" { print $2 }' "$file"
    done | sort -u
}

# Asks for all that no option gave. It changes nothing.
questions() {
    plan_reset
    main_file=$main_config
    [ "$reset_config" -eq 0 ] || main_file=$default_config
    reads_config_dir "$main_file" || fail "$not_included$(reset_hint -)"
    if [ -z "$port" ]; then
        # This script refuses any other port than the one that another settings file sets.
        ports_set=$(other_ports)
        debug "Ports that '$main_file' and other files in '$config_dir' set: $(quoted "$ports_set")."
        port_now=
        case $port_before in *' '*) ;; *) port_now=$port_before ;; esac
        # Without a question, only a port that a line sets, and never one of two. Else the check of the question stops this run.
        can_ask || [ -z "$port_now" ] || set_on_purpose port || port_now=
        port=$(only_one "$ports_set")
        can_ask || [ "$ports_set" != "$port_now" ] || port=$ports_set
        if [ -n "$port" ]; then
            check check_port "$port"
            log "SSH stays on port '$port', as another SSH settings file sets it. To change it, remove the Port line there first."
        else
            ask "SSH port to use${port_now:+. Enter keeps the one it uses now}" "$port_now" check_port
            [ -z "$back" ] || return 0
            port=$answer
        fi
    else
        from_flag "SSH port" --ssh-port "$port"
    fi
    if [ -n "$allow_password" ]; then
        from_flag "Logins with a password" --ssh-allow-password-login yes
    else
        keyboard_note=
        [ "$(ssh_setting kbdinteractiveauthentication)" != yes ] ||
            keyboard_note=". Keyboard-interactive login, which can ask for one too, is on now and goes off with both answers"
        ask_yes "Allow logins with a password? Anyone who can reach the port can then try passwords$keyboard_note" n
        [ -z "$back" ] || return 0
        allow_password=$answer
    fi
    if [ -z "$allow_root" ]; then
        # Without a way for root to log in, only a no is possible.
        allow_root=1
        find_problem check_users root
        allow_root=0
        if [ -z "$problem" ]; then
            # With password login, root can get in with a password too. An earlier yes without that does not count.
            ask_about="password login $allow_password"
            ask_yes "Let root log in too? Whoever gets in as root controls everything" n
            [ -z "$back" ] || return 0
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
    # This run takes these lines away, and must not let in whom they refuse.
    refusals=$({
        [ ! -f "$config_file" ] || refusals_in "$config_file"
        [ "$reset_config" -eq 0 ] || refusals_in "$main_config"
    })
    refused_users=$(printf '%s\n' "$refusals" | sed -n 's/^user //p')
    refusing_lines=$(printf '%s\n' "$refusals" | sed -n 's/^line //p' | paste -sd , - | sed 's/,/, /g')
    if [ -n "$refusing_lines" ]; then
        [ -n "$users" ] || can_ask || fail "This run would drop lines that refuse users now, and it cannot tell whom: $refusing_lines. Nothing was changed. Remove these lines, or give the users who may log in with --user <userName>."
        warn "This run drops lines that refuse users now: $refusing_lines. Users who may log in after this can then do so from every address and in any group."
    fi
    if [ -z "$users" ]; then
        with='an SSH key'
        [ "$allow_password" -eq 0 ] || with='an SSH key or a password'
        can_log_in=$({
            key_users
            [ "$allow_password" -eq 0 ] || getent passwd | cut -d: -f1 | while read -r name; do ! has_password "$name" || printf '%s\n' "$name"; done
        } | LC_ALL=C grep -E "$name_pattern" | awk '$0 != "root" && !seen[$0]++')
        ! can_ask || [ -n "$can_log_in" ] || fail "No user has $with yet. Run create-user.sh first."
        users_now=$(allowed_now | while read -r name; do matches "$refused_users" "$name" || printf '%s\n' "$name"; done)
        [ -z "$refused_users" ] || log "DenyUsers refuses these users now, so they are left out: $(quoted "$refused_users")."
        ticked=$(printf '%s\n' "$users_now" | paste -sd ' ' -)
        debug "Users with $with, without root: $(quoted "$can_log_in"). AllowUsers names now: $(quoted "$users_now")."
        # The user who runs this is the one most likely to need it. Without a question, only the ones of now stay.
        if can_ask; then
            matches "$refused_users" "${SUDO_USER:-}" || ticked="${SUDO_USER:-} $ticked"
            # Whom these lines refuse is not worked out here, so the user picks everyone.
            [ -z "$refusing_lines" ] || ticked=
            debug "These start ticked, if they have $with: $(quoted "$ticked"), with the one who called sudo in front."
        fi
        lost_users=$(printf '%s\n' "$users_now" | while read -r name; do printf '%s\n' "$can_log_in" | grep -Fxq -e "$name" || printf '%s\n' "$name"; done)
        [ -z "$lost_users" ] ||
            warn "AllowUsers lets these users in now, but they cannot log in after this, without $with: $(quoted "$lost_users"). Add one and run this again to keep them."
        # This run replaces that file, and a name without the address would let the user in from everywhere.
        address_limits=
        [ ! -f "$config_file" ] || address_limits=$(allow_entries_in "$config_file" | awk '/@/')
        if [ -n "$address_limits" ]; then
            can_ask || fail "The AllowUsers line in '$config_file' has an address limit that this script cannot keep: $(quoted "$address_limits"). Nothing was changed. Give the users who may log in from every address with --user <userName>."
            warn "The address limit in the AllowUsers line of '$config_file' is not kept: $(quoted "$address_limits"). Users who may log in can then do so from every address."
        fi
        answer=$(only_one "$can_log_in")
        # Never let in a user whom SSH refuses now without a question, and never lock out the user who runs this without one. Root has a
        # question of its own.
        if [ -n "$refusing_lines" ] || matches "$refused_users" "$answer" ||
            { [ -n "$allow_names" ] && ! printf '%s\n' "$users_now" | grep -Fxq -e "$answer"; } ||
            { [ "${SUDO_USER:-root}" != root ] && ! printf '%s\n' "$can_log_in" | grep -Fxq -e "$SUDO_USER"; }; then
            answer=
        fi
        if [ -n "$answer" ]; then
            check check_users "$answer"
            log "User '$answer' may log in, as the only one with $with."
        else
            table_rows 'User|ID|Home' "$(printf '%s\n' "$can_log_in" | user_rows)"
            # With a reset, other lines can go, and then the earlier ticks do not count.
            ask_about=$(printf '%s\n' "$refusals" | tr '\t\n' '  ')
            tick "Users who may log in. Only users with $with are listed" "$ticked" "$table_body" check_users "$table_head"
            [ -z "$back" ] || return 0
        fi
        users=" $answer"
    else
        from_flag "Users who may log in" --user "${users# }"
    fi
    case "$allow_root$users " in 0*|*' root '*) ;; *) users=" root$users" ;; esac
    caller=${SUDO_USER:-root}
    keep_option="--user $caller"
    [ "$caller" != root ] || keep_option=--ssh-allow-root-login
    case "$users " in
        *" $caller "*) ;;
        *) ! can_log_in_now "$caller" || warn_alone "You run this as '$caller', who will not be able to log in over SSH after this. To keep that login, give '$caller' an SSH key, and run this again with '$keep_option' added." ;;
    esac
    # The defaults of the next questions are what SSH uses now, also after a reset. A new system has no line of its own for these.
    tries_now=3 block_now=n x11_now=n
    ! set_on_purpose maxauthtries || tries_now=$value_now
    ! set_on_purpose disableforwarding || [ "$value_now" != yes ] || block_now=y
    ! set_on_purpose x11forwarding || [ "$value_now" != yes ] || x11_now=y
    if [ -n "$max_tries" ]; then
        from_flag "Login tries per connection" --ssh-max-login-tries "$max_tries"
    elif [ -n "$(check_tries "$tries_now")" ]; then
        max_tries=$tries_now
        log "Login tries per connection stay at '$tries_now', which is not from 1 to 10. To change that, use --ssh-max-login-tries <tryCount>."
    else
        ask "Login tries per connection, from 1 to 10. Each key your SSH program offers counts as one" "$tries_now" check_tries
        [ -z "$back" ] || return 0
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
    reset_given=0
    while [ $# -gt 0 ]; do
        case $1 in
            --ssh-port) [ $# -ge 2 ] || fail "--ssh-port needs a value."; port=$2; shift 2 ;;
            --user)
                [ $# -ge 2 ] || fail "--user needs a value."
                case $2 in *[\ ,]*) fail "--user takes one name, not '$2'. For more users, repeat it: --user <userName> --user <userName>" ;; esac
                users="$users $2"
                shift 2 ;;
            --ssh-allow-root-login) allow_root=1; shift ;;
            --ssh-allow-password-login) allow_password=1; shift ;;
            --ssh-max-login-tries) [ $# -ge 2 ] || fail "--ssh-max-login-tries needs a value."; max_tries=$2; shift 2 ;;
            --ssh-block-forwarding) block_forwarding=1; shift ;;
            --ssh-allow-x11-forwarding) allow_x11=1; shift ;;
            --ssh-reset-config) reset_given=1; shift ;;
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
            find_default_config
            not_included="'$main_config' does not include '$config_dir/*.conf', so the new settings would be ignored."
            if reads_config_dir "$main_config"; then
                machine_passed "'$main_config' includes '$config_dir/*.conf'."
            elif [ -n "$default_config" ] && { [ "$reset_given" -eq 1 ] || can_ask; }; then
                machine_passed "'$main_config' does not include '$config_dir/*.conf', but the default file of this system does."
            else
                machine_failed "$not_included$(reset_hint -)"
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

    [ "$reset_given" -eq 0 ] || [ -n "$default_config" ] ||
        fail "--ssh-reset-config cannot be used here, as this system keeps no default '$main_config'. Nothing was changed. Remove the lines that clash by hand."
    check_given check_port "$port"
    check_given check_users "${users# }"
    check_given check_tries "$max_tries"
    [ "$block_forwarding$allow_x11" != 11 ] ||
        fail "--ssh-block-forwarding also blocks X11 forwarding, so it cannot be used with --ssh-allow-x11-forwarding. Leave one of them out."
    # sshd refuses to show its settings without this folder.
    run mkdir -p /run/sshd
    show_read sshd -T
    # For setting_list, until read_settings reads the new settings. User names keep their capital letters.
    effective=$(sshd -T 2>/dev/null | awk '{ $1 = tolower($1); print }')
    ssh_now=$(printf '%s\n' "$effective" | tr '[:upper:]' '[:lower:]')
    allow_names=$(setting_list allowusers | sed 's/@.*//')
    port_before=$(printf '%s\n' "$ssh_now" | awk '$1 == "port" { print $2 }' | sort -u | paste -sd ' ' -)
    # Root and password logins start at no in the questions, also when they are on. So this line says what is on now.
    log "SSH now: port '${port_before:-unknown}', root login '$(ssh_setting permitrootlogin)', password login '$(ssh_setting passwordauthentication)', keyboard-interactive login '$(ssh_setting kbdinteractiveauthentication)'."
    back_run questions 'reset_config port allow_password allow_root users max_tries block_forwarding allow_x11'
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
    check_port_free

    # Port adds up across files, so a second Port line would keep another port open.
    write_port=1
    for file in "$main_file" "$config_dir"/*.conf; do
        [ -f "$file" ] && [ "$file" != "$config_file" ] || continue
        for other_port in $(awk 'tolower($1) == "port" { print $2 }' "$file"); do
            [ "$other_port" = "$port" ] || {
                hint=
                [ "$file" != "$main_config" ] || hint=$(reset_hint "$(awk 'tolower($1) == "port" { print NR; exit }' "$file")")
                fail "'$file' already sets port '$other_port'. Remove that line and run this again.$hint"
            }
            write_port=0
            debug "'$file' sets port '$port' already, so the new file has no Port line."
        done
    done
    debug "SSH service: $service. Write Port line: $write_port."

    # With -p, only those who could read the file can read the copy.
    if [ "$reset_config" -eq 1 ]; then
        # So the file that is removed after a failed copy is always one that this run made.
        if [ -e "$backup" ] || [ -L "$backup" ]; then fail "'$backup' is there already, so nothing was changed. Run this again."; fi
        run cp -p "$main_config" "$backup" || {
            # A part of the file would look like a good copy.
            run rm -f "$backup" || :
            fail "Could not save '$main_config' as '$backup', so nothing was changed."
        }
        warn "Old '$main_config' saved as '$backup'."
    fi

    # SSH reads only names that end in .conf, so it does not read the copy.
    save_own "$config_file"

    work_dir=$(mktemp -d)
    trap 'on_exit "$?"' 0
    if [ -f "$config_file" ]; then
        cp -p "$config_file" "$work_dir/previous.conf"
        debug "The old '$config_file' is kept until SSH is back on port '$port'."
    fi
    if [ "$reset_config" -eq 1 ]; then
        cp -p "$main_config" "$work_dir/previous-main.conf"
        debug "The old '$main_config' is kept until then too."
    fi

    log "Writing '$config_file'."
    {
        fus_header 'SSH server settings'
        [ "$write_port" -eq 0 ] || printf 'Port %s\n' "$port"
        printf 'PermitRootLogin %s\n' "$root_login"
        printf 'PermitEmptyPasswords no\n'
        printf 'PubkeyAuthentication yes\n'
        printf 'PasswordAuthentication %s\n' "$password_login"
        printf 'KbdInteractiveAuthentication no\n'
        printf 'DisableForwarding %s\n' "$disable_forwarding"
        printf 'X11Forwarding %s\n' "$x11_forwarding"
        printf 'MaxAuthTries %s\n' "$max_tries"
        printf '# Only these users can log in. For more than one, put a space between the names: AllowUsers <userName> <userName>\n'
        printf 'AllowUsers%s\n' "$users"
    } > "$work_dir/new.conf"
    ! fus_same "$config_file" "$work_dir/new.conf" || debug "'$config_file' is right already. Only the time of the last sync changes."
    # Without this, a pipe that closes, as with "| tee", would end the script at once and skip on_exit.
    trap '' PIPE
    undo='file'
    allow_port_in_selinux
    run install -m 644 "$work_dir/new.conf" "$config_file"
    if [ "$reset_config" -eq 1 ]; then
        log "Putting the default '$main_config' of this system back."
        # Without -p, the file keeps its owner and mode.
        run cp "$default_config" "$main_config"
    fi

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
    restart_ssh "$port" || undo_fail "SSH did not start on port '$port'."
    is_listening || undo_fail "SSH did not open port '$port' on $(quoted "$missing")."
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
        if [ -z "${FEBKOSQ8_SETUP_STEPS:-}" ]; then
            warn_alone "The SSH port changed. If you use firewall.sh or fail2ban.sh, run them again."
        else
            # In a run of setup-machine.sh, both steps come after this one, so only one that is not in the run is named.
            run_again=
            case " $FEBKOSQ8_SETUP_STEPS " in *' firewall '*) ;; *) ! command -v ufw >/dev/null 2>&1 || run_again=' firewall.sh' ;; esac
            case " $FEBKOSQ8_SETUP_STEPS " in
                *' fail2ban '*) ;;
                *) ! command -v fail2ban-client >/dev/null 2>&1 || run_again="$run_again${run_again:+ and} fail2ban.sh" ;;
            esac
            if [ -n "$run_again" ]; then
                warn "The SSH port changed. Run again:$run_again."
            else
                debug "The SSH port changed. The steps of this run that need it come later."
            fi
        fi
    fi
    warn_session "Keep this session open. Test from a new terminal: ssh -p $port ${users##* }@<address>"
}

main "$@"
