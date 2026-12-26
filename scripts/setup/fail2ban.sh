#!/bin/sh
# Installs Fail2Ban and bans addresses with too many failed SSH logins. By default for one hour, after three in ten minutes.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/fail2ban.sh | sudo sh -s -- [--fail2ban-never-ban <addressOrRange>] [--fail2ban-ban-after-failed-logins <failedLoginCount>] [--fail2ban-ban-duration <banDuration>] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.7.1'
title='Fail2ban setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs Fail2Ban and bans addresses with too many failed SSH logins. By default for one hour, after three in ten minutes.'
usage='fail2ban.sh [--fail2ban-never-ban <addressOrRange>] [--fail2ban-ban-after-failed-logins <failedLoginCount>] [--fail2ban-ban-duration <banDuration>] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

config_file=/etc/fail2ban/jail.d/zz-sshd.local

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

install_packages() {
    if command -v apt-get >/dev/null 2>&1; then
        run env DEBIAN_FRONTEND=noninteractive apt-get update </dev/null
        run env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 install -y "$@" </dev/null
    elif command -v dnf >/dev/null 2>&1; then
        run dnf install -y "$@" </dev/null
    else
        run pacman -S --needed --noconfirm "$@" </dev/null
    fi
}

check_failed_logins() {
    in_range "$1" 1 999999999 || printf "Not a number of failed logins: '%s'. Use a whole number, from 1.\n" "$1"
}

check_duration() {
    printf '%s\n' "$1" | grep -Eq '^[1-9][0-9]{0,4}[mhd]$' ||
        printf "Not a ban time: '%s'. Use a number with m, h or d, such as 30m, 1h or 7d.\n" "$1"
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    failed_logins=
    duration=
    # This computer, and the address range Tailscale uses.
    ignore='127.0.0.1/8 ::1 100.64.0.0/10'
    extra=
    while [ $# -gt 0 ]; do
        case $1 in
            --fail2ban-never-ban) [ $# -ge 2 ] || fail "--fail2ban-never-ban needs a value."; extra="$extra $2"; shift 2 ;;
            --fail2ban-ban-after-failed-logins) [ $# -ge 2 ] || fail "--fail2ban-ban-after-failed-logins needs a value."; failed_logins=$2; shift 2 ;;
            --fail2ban-ban-duration) [ $# -ge 2 ] || fail "--fail2ban-ban-duration needs a value."; duration=$2; shift 2 ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    [ "$machine_ok" -eq 0 ] || machine_sshd
    machine_packages "this script supports apt, dnf and pacman. None of them was found." apt-get dnf pacman
    machine_end

    check_given check_addresses "${extra# }"
    check_given check_failed_logins "$failed_logins"
    check_given check_duration "$duration"
    # The defaults of the questions are what an earlier run set.
    never_now='' failed_now='' ban_now=''
    if can_ask && [ -f "$config_file" ]; then
        never_now=$(sed -n 's/^ignoreip = //p' "$config_file" | tr ' ' '\n' | grep -vxF -e "$(printf '%s\n' "$ignore" | tr ' ' '\n')" | paste -sd ' ' -)
        failed_now=$(sed -n 's/^maxretry = //p' "$config_file")
        ban_now=$(sed -n 's/^bantime = //p' "$config_file")
        debug "An earlier run set in '$config_file': never ban $(quoted "$never_now"), failed logins $(quoted "$failed_now"), ban time $(quoted "$ban_now"). These are the defaults."
    elif can_ask; then
        debug "There is no '$config_file' of an earlier run, so the usual defaults are used."
    fi
    if [ -z "$extra" ]; then
        ask_kept "Addresses to never ban, next to this computer and Tailscale devices, separated by spaces" "$never_now" check_addresses
        extra=$answer
    else
        from_flag "Addresses to never ban" --fail2ban-never-ban "${extra# }"
    fi
    if [ -n "$failed_logins" ]; then
        from_flag "Failed logins before a ban" --fail2ban-ban-after-failed-logins "$failed_logins"
    else
        ask "Failed logins before a ban" "${failed_now:-3}" check_failed_logins
        failed_logins=$answer
    fi
    if [ -n "$duration" ]; then
        from_flag "Ban time" --fail2ban-ban-duration "$duration"
    else
        ask "Ban time, such as 30m, 1h or 7d" "${ban_now:-1h}" check_duration
        duration=$answer
    fi
    for address in $extra; do ignore="$ignore $address"; done

    run mkdir -p /run/sshd
    show_read sshd -T
    ports=$(sshd -T | awk 'tolower($1) == "port" { print $2 }' | sort -u | paste -sd, -)
    [ -n "$ports" ] || fail "Could not read the SSH port."
    debug "SSH ports: $ports. Never ban: $ignore. Ban after '$failed_logins' failed logins, for '$duration'."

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

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0
    if [ -f "$config_file" ]; then
        cp "$config_file" "$work_dir/previous"
        debug "The old '$config_file' is kept until Fail2Ban accepts the new one."
    else
        debug "There is no old '$config_file'. If Fail2Ban does not accept the new one, it is removed."
    fi

    log "Fail2Ban will watch SSH on port '$ports'."
    show_write "$config_file"
    cat > "$config_file" <<EOF
# Written by fail2ban.sh. Running it again replaces this file.
[sshd]
enabled = true
port = $ports
backend = systemd
ignoreip = $ignore
bantime = $duration
findtime = 10m
maxretry = $failed_logins
banaction = nftables-multiport
EOF

    show_read fail2ban-client -t
    if ! fail2ban-client -t; then
        if [ -f "$work_dir/previous" ]; then
            run cp "$work_dir/previous" "$config_file"
        else
            run rm -f "$config_file"
        fi
        fail "Fail2Ban did not accept the settings. The old settings are back."
    fi

    service_state fail2ban before
    run systemctl enable --quiet fail2ban
    run systemctl restart fail2ban
    show_read fail2ban-client status sshd
    tries=0
    until fail2ban-client status sshd 2>/dev/null; do
        tries=$((tries + 1))
        [ "$tries" -lt 15 ] || fail "Fail2Ban did not start. Check: sudo journalctl -u fail2ban"
        sleep 1
    done
    debug "Fail2Ban watches SSH. Tries that failed before that: '$tries'."
    service_state fail2ban after
    success "Never banned: $ignore"
}

main "$@"
