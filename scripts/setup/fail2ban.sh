#!/bin/sh
# Installs Fail2Ban and bans addresses with too many failed SSH logins. By default for one hour, after three in ten minutes.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/fail2ban.sh | sudo sh -s -- [--fail2ban-never-ban <addressOrRange>] [--fail2ban-never-ban-tailscale|--no-fail2ban-never-ban-tailscale] [--fail2ban-ban-after-failed-logins <failedLoginCount>] [--fail2ban-ban-duration <banDuration>] [--uninstall] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.11.0'
title='Fail2ban setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs Fail2Ban and bans addresses with too many failed SSH logins. By default for one hour, after three in ten minutes.'
usage='fail2ban.sh [--fail2ban-never-ban <addressOrRange>] [--fail2ban-never-ban-tailscale|--no-fail2ban-never-ban-tailscale] [--fail2ban-ban-after-failed-logins <failedLoginCount>] [--fail2ban-ban-duration <banDuration>] [--uninstall] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

config_file=/etc/fail2ban/jail.d/zz-sshd.local
# The IPv4 and IPv6 addresses that Tailscale gives to devices.
tailscale_ranges='100.64.0.0/10 fd7a:115c:a1e0::/48'
tailscale_clash='--fail2ban-never-ban-tailscale and --no-fail2ban-never-ban-tailscale cannot be used together. Choose one.'
old_addresses='127.0.0.1/8 ::1 100.64.0.0/10'

# The name in the log lines and of the state file.
state_script=fail2ban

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

check_failed_logins() {
    in_range "$1" 1 999999999 || printf "Not a number of failed logins: '%s'. Use a whole number, from 1.\n" "$1"
}

check_duration() {
    printf '%s\n' "$1" | grep -Eq '^[1-9][0-9]{0,4}[mhd]$' ||
        printf "Not a ban time: '%s'. Use a number with m, h or d, such as 30m, 1h or 7d.\n" "$1"
}

# Usage: setting_now NAME. Prints what Fail2Ban uses for SSH now: from the service, or from its settings files when the service is off.
# "get" shows the addresses as a drawn list.
setting_now() {
    now=
    if command -v fail2ban-client >/dev/null 2>&1; then
        now=$(fail2ban-client get sshd "$1" 2>/dev/null | sed -n 's/^[|`]- //p; /^-*[0-9][0-9.]*$/p') || :
        [ -n "$now" ] || now=$(setting_in_files "$1")
    fi
    # Such as when Fail2Ban was removed.
    [ -n "$now" ] || [ ! -f "$config_file" ] || now=$(sed -n "s/^$1 = //p" "$config_file")
    [ -z "$now" ] || printf '%s\n' "$now" | paste -sd ' ' -
}

# Usage: setting_in_files NAME [FOLDER]. Prints what the settings files say for SSH, in FOLDER or in /etc/fail2ban.
# -d shows each setting as a list such as ['set', 'sshd', 'bantime', '1h'].
setting_in_files() {
    fail2ban-client -d ${2:+-c "$2"} 2>/dev/null | awk -v name="$1" '
        { gsub(/[][",\047]+/, " "); gsub(/ +/, " "); sub(/^ /, ""); sub(/ $/, "") }
        $1 == "set" && $2 == "sshd" && ($3 == name || $3 == "add" name) { sub(/^[^ ]+ [^ ]+ [^ ]+ ?/, ""); print }' | paste -sd ' ' - || :
}

# Prints the addresses to never ban from our file, for when Fail2Ban is not there to read it. A value can go on in lines with spaces in front.
addresses_in_our_file() {
    [ ! -f "$config_file" ] || awk '
        /^[ \t]*[#;]/ { next }
        /^ignoreip[ \t]*[=:]/ { sub(/^ignoreip[ \t]*[=:]/, ""); inside = 1; print; next }
        inside && /^[ \t]+[^ \t]/ { print; next }
        { inside = 0 }' "$config_file" | tr ',\t' '  ' | paste -sd ' ' -
}

# Succeeds when version 1.10.1 or older wrote our file. The header has the version, and the oldest ones have none.
is_older_file() {
    is_managed "$config_file" || return 1
    ! sed -n 's/^# Managed by fus: .* @ v//p' "$config_file" | head -n 1 |
        awk -F . '{ newer = $1 > 1 || ($1 == 1 && $2 >= 11) } END { exit !newer }'
}

# Sets $never_files to the addresses to never ban from the user's own files, and $never_all to the ones of now. Needs $work_dir.
read_never_ban() {
    never_files='' never_all='' files_read=0
    if command -v fail2ban-client >/dev/null 2>&1 && [ -d /etc/fail2ban/jail.d ]; then
        # Fail2Ban reads a copy, in which SSH is always on, as it only shows what is on. With -L the copy has no links, which could
        # lead back to the real files. It complains about a link that leads nowhere, and that one has nothing to read.
        cp -RL /etc/fail2ban "$work_dir/config" 2>/dev/null || :
        printf '[sshd]\nenabled = true\nbackend = systemd\n' > "$work_dir/config/jail.d/zzz-sshd.local"
        if fail2ban-client -d -c "$work_dir/config" 2>/dev/null | grep "'sshd'" >/dev/null; then
            files_read=1
            never_all=$(each_once "$(setting_in_files ignoreip "$work_dir/config")")
            # Our file wins over the others, so they are read without it.
            rm -f "$work_dir/config/jail.d/${config_file##*/}"
            never_files=$(each_once "$(setting_in_files ignoreip "$work_dir/config")")
        fi
    fi
    if [ "$files_read" -eq 0 ]; then
        debug "Fail2Ban is not there or cannot read its settings files, so the addresses come from our file or the service."
        never_all=$(each_once "$(addresses_in_our_file)")
        [ -n "$never_all" ] || never_all=$(each_once "$(setting_now ignoreip)")
    fi
    is_older_file || return 0
    # The older version always wrote these three, so here they are nobody's choice.
    debug "'$config_file' is from an older version, which added '$old_addresses' by itself. Only the ones in your own files stay."
    never_added=
    for address in $never_all; do
        case " $old_addresses " in *" $address "*) ;; *) never_added="$never_added $address" ;; esac
    done
    never_all=${never_added# }
    [ -n "$never_all" ] || { never_all=$never_files; return 0; }
    for address in $old_addresses; do
        case " $never_files " in *" $address "*) never_all="$never_all $address" ;; esac
    done
}

# Puts the settings file of before back, or removes ours when there was none. Needs $work_dir.
old_settings_back() {
    if [ -f "$work_dir/previous" ]; then
        run cp "$work_dir/previous" "$config_file"
    else
        run rm -f "$config_file"
    fi
}

# Usage: restart_fail2ban COMMAND... Restarts it, and waits until "fail2ban-client COMMAND" works. Returns 1 when it does not.
restart_fail2ban() {
    run systemctl restart fail2ban || return 1
    show_read fail2ban-client "$@"
    tries=0
    until fail2ban-client "$@" 2>/dev/null; do
        tries=$((tries + 1))
        [ "$tries" -lt 15 ] || return 1
        sleep 1
    done
    debug "Fail2Ban runs. Tries that failed before that: '$tries'."
}

# Usage: sorted ADDRESSES. Prints them in a fixed order, to compare two lists.
sorted() {
    printf '%s\n' "$1" | tr ' ' '\n' | sort -u | paste -sd ' ' -
}

# Usage: each_once ADDRESSES. Prints them with a space between them, each one once.
each_once() {
    printf '%s\n' "$1" | tr ' ' '\n' | awk 'NF && !seen[$0]++' | paste -sd ' ' -
}

# Usage: set_on_purpose NAME VALUE PACKAGE_VALUE. Succeeds when VALUE is not the one that the package comes with, or a file next to the
# ones of the package sets it.
set_on_purpose() {
    [ -n "$2" ] || return 1
    [ "$2" = "$3" ] || return 0
    for file in /etc/fail2ban/jail.local /etc/fail2ban/jail.d/*; do
        [ ! -f "$file" ] || ! grep -Eq "^$1[[:space:]]*[=:]" "$file" || return 0
    done
    return 1
}

# Usage: time_text TIME. Prints a number of seconds with m, h or d when it fits. Anything else stays as it is.
time_text() {
    case $1 in
        ''|0*|*[!0-9]*) printf '%s\n' "$1" ;;
        *)
            if [ $(($1 % 86400)) -eq 0 ]; then echo "$(($1 / 86400))d"
            elif [ $(($1 % 3600)) -eq 0 ]; then echo "$(($1 / 3600))h"
            elif [ $(($1 % 60)) -eq 0 ]; then echo "$(($1 / 60))m"
            else printf '%s\n' "$1"; fi ;;
    esac
}

# Asks for all that no option gave.
questions() {
    if [ -z "$extra" ]; then
        # The question does not take these, such as a host name.
        [ -z "$never_odd" ] || log "These stay on the list of addresses to never ban, as they are set now: $(quoted "${never_odd# }")."
        ignore=${never_odd# }
        ask_kept "Addresses to never ban, separated by spaces" "$never_now" check_addresses
        extra=$answer
    else
        from_flag "Addresses to never ban" --fail2ban-never-ban "$(each_once "$extra")"
    fi
    case " $extra " in *" ${tailscale_ranges% *} "*) range_given=1 ;; *) range_given=0 ;; esac
    if [ "$never_tailscale" = 1 ]; then
        from_flag "Never ban Tailscale devices" --fail2ban-never-ban-tailscale yes
    elif [ "$never_tailscale" = 0 ]; then
        from_flag "Never ban Tailscale devices" --no-fail2ban-never-ban-tailscale no
    elif [ "$has_tailscale" -eq 1 ] && [ "$range_given" -eq 0 ]; then
        ask_yes "Never ban your Tailscale devices? With yes, they can try to log in over SSH as often as they want" "$tailscale_now"
        never_tailscale=$answer
    else
        debug "Not asked about Tailscale devices. Tailscale found: $has_tailscale. Their range is in the list of addresses: $range_given."
        [ "$tailscale_now" = n ] || never_tailscale=1
    fi
    if [ -n "$failed_logins" ]; then
        from_flag "Failed logins before a ban" --fail2ban-ban-after-failed-logins "$failed_logins"
    elif [ -n "$failed_now" ] && [ -n "$(check_failed_logins "$failed_now")" ]; then
        failed_logins=$failed_now
        log "Failed logins before a ban stay at '$failed_now', which the question does not take. To change that, use --fail2ban-ban-after-failed-logins <failedLoginCount>."
    else
        ask "Failed logins before a ban" "${failed_now:-3}" check_failed_logins
        failed_logins=$answer
    fi
    [ -z "$back" ] || return 0
    if [ -n "$duration" ]; then
        from_flag "Ban time" --fail2ban-ban-duration "$duration"
    elif [ -n "$ban_now" ] && [ -n "$(check_duration "$ban_now")" ]; then
        duration=$ban_now
        log "The ban time stays at '$ban_now', which the question does not take. In Fail2Ban, a time below 0 is a ban without an end. To change that, use --fail2ban-ban-duration <banDuration>."
    else
        ask "Ban time, such as 30m, 1h or 7d" "${ban_now:-1h}" check_duration
        duration=$answer
    fi
}

# Removes Fail2Ban and our settings for it. Your own settings files stay.
uninstall() {
    stop_service fail2ban.service
    # The first one only brings the others along on Fedora and RHEL-like systems.
    remove_packages fail2ban fail2ban-server
    check_gone fail2ban-client Fail2Ban
    if is_managed "$config_file"; then run rm -f "$config_file"; else debug "'$config_file' is missing or not from this script."; fi
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    uninstall=0
    failed_logins=
    duration=
    ignore=
    extra=
    never_tailscale=
    while [ $# -gt 0 ]; do
        case $1 in
            --fail2ban-never-ban) [ $# -ge 2 ] || fail "--fail2ban-never-ban needs a value."; extra="$extra $2"; shift 2 ;;
            --fail2ban-never-ban-tailscale)
                [ "$never_tailscale" != 0 ] || fail "$tailscale_clash"
                never_tailscale=1; shift ;;
            --no-fail2ban-never-ban-tailscale)
                [ "$never_tailscale" != 1 ] || fail "$tailscale_clash"
                never_tailscale=0; shift ;;
            --fail2ban-ban-after-failed-logins) [ $# -ge 2 ] || fail "--fail2ban-ban-after-failed-logins needs a value."; failed_logins=$2; shift 2 ;;
            --fail2ban-ban-duration) [ $# -ge 2 ] || fail "--fail2ban-ban-duration needs a value."; duration=$2; shift 2 ;;
            --uninstall) uninstall=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    [ "$uninstall" -eq 0 ] || { machine_end; uninstall; return 0; }
    [ "$machine_ok" -eq 0 ] || machine_sshd
    machine_packages "this script supports apt, dnf and pacman. None of them was found." apt-get dnf pacman
    machine_end

    check_given check_addresses "${extra# }"
    check_given check_failed_logins "$failed_logins"
    check_given check_duration "$duration"
    # The defaults are what is in force now. A value that only comes with the package does not count.
    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0
    show_read fail2ban-client get sshd ignoreip
    never_now='' never_odd='' window=10m tailscale_now=n
    read_never_ban
    # Only both ranges together are the Tailscale option. One alone is an address of the user.
    case " $never_all " in *" ${tailscale_ranges% *} "*) case " $never_all " in *" ${tailscale_ranges#* } "*) tailscale_now=y ;; esac ;; esac
    for address in $never_all; do
        case $tailscale_now:" $tailscale_ranges " in y:*" $address "*) continue ;; esac
        if [ -z "$(check_addresses "$address")" ]; then never_now="$never_now $address"; else never_odd="$never_odd $address"; fi
    done
    never_now=${never_now# }
    has_tailscale=0
    if command -v tailscale >/dev/null 2>&1 || ip link show dev tailscale0 >/dev/null 2>&1; then has_tailscale=1; fi
    failed_now=$(setting_now maxretry)
    ban_now=$(time_text "$(setting_now bantime)")
    window_now=$(time_text "$(setting_now findtime)")
    debug "Fail2Ban now: never ban $(quoted "$never_all"), from your own files $(quoted "$never_files"), failed logins $(quoted "$failed_now"), ban time $(quoted "$ban_now"), time window $(quoted "$window_now")."
    set_on_purpose maxretry "$failed_now" 5 || failed_now=
    set_on_purpose bantime "$ban_now" 10m || ban_now=
    ! set_on_purpose findtime "$window_now" 10m || window=$window_now
    debug "Defaults from that: failed logins $(quoted "$failed_now"), ban time $(quoted "$ban_now"). An empty one was not set on purpose or could not be read, so the usual default is used."
    [ "$window" = 10m ] || log "Failed logins count together within '$window', as now."
    back_run questions 'ignore extra never_tailscale failed_logins duration'
    ignore="$ignore $extra"
    [ "$never_tailscale" != 1 ] || ignore="$tailscale_ranges $ignore"
    ignore=$(each_once "$ignore")
    # Without this line the user's own files count, also when they change later. An empty one is for who cleared what those files set.
    never_line="ignoreip =${ignore:+ $ignore}
"
    if [ "$(sorted "$ignore")" = "$(sorted "$never_files")" ]; then
        never_line=
        debug "The addresses are the ones of your own files, or there are none. So our file does not set them."
    fi

    run mkdir -p /run/sshd
    show_read sshd -T
    ports=$(sshd -T | awk 'tolower($1) == "port" { print $2 }' | sort -u | paste -sd, -)
    [ -n "$ports" ] || fail "Could not read the SSH port."
    debug "SSH ports: $ports. Never ban: ${ignore:-$none_text}. Ban after '$failed_logins' failed logins within '$window', for '$duration'."

    log "Installing Fail2Ban."
    if command -v pacman >/dev/null 2>&1; then
        install_packages fail2ban nftables python-systemd
    elif command -v dnf >/dev/null 2>&1; then
        enable_epel
        # The package fail2ban also brings firewalld, which clashes with UFW.
        install_packages fail2ban-server nftables python3-systemd
    else
        install_packages fail2ban nftables python3-systemd
    fi

    if [ -f "$config_file" ]; then
        cp "$config_file" "$work_dir/previous"
        debug "The old '$config_file' is kept until Fail2Ban accepts the new one."
    else
        debug "There is no old '$config_file'. If Fail2Ban does not accept the new one, it is removed."
    fi

    log "Fail2Ban will watch SSH on port '$ports'."
    save_own "$config_file"
    show_write "$config_file"
    cat > "$config_file" <<EOF
$(fus_header 'Fail2Ban settings for SSH')
[sshd]
enabled = true
port = $ports
backend = systemd
${never_line}bantime = $duration
findtime = $window
maxretry = $failed_logins
banaction = nftables-multiport
EOF

    show_read fail2ban-client -t
    if ! fail2ban-client -t; then
        old_settings_back
        fail "Fail2Ban did not accept the settings. The old settings are back."
    fi

    service_state fail2ban before
    run systemctl enable --quiet fail2ban
    if ! restart_fail2ban status sshd; then
        warn "Fail2Ban did not start with the new settings, so the old ones come back."
        old_settings_back
        # Not "status sshd", as the old settings may not watch SSH.
        restart_fail2ban ping ||
            fail "The old settings are back, but Fail2Ban does not start with them either, so nobody is banned. Check: sudo journalctl -u fail2ban"
        fail "Fail2Ban did not start with the new settings. The old settings are back, and Fail2Ban runs with them. Check: sudo journalctl -u fail2ban"
    fi
    service_state fail2ban after
    success "Never banned: ${ignore:-$none_text}"
}

main "$@"
