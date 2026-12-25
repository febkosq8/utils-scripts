#!/bin/sh
# Turns on daily automatic updates. Package lists refresh at 02:00 and updates install at 03:00, server time.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/ubuntu/auto-updates.sh | sudo sh -s -- [--auto-updates-reboot-at HH:MM] [--defaults] [--verbose] [--state-dir DIR]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.3.0'
title='Automatic updates setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Turns on daily automatic updates. Package lists refresh at 02:00 and updates install at 03:00, server time.'
usage='auto-updates.sh [--auto-updates-reboot-at HH:MM] [--defaults] [--verbose] [--state-dir DIR] [--help]'

# The name in the log lines and of the state file.
state_script='auto-updates'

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

set_timer() {
    mkdir -p "/etc/systemd/system/$1.d"
    cat > "/etc/systemd/system/$1.d/override.conf" <<EOF
[Timer]
OnCalendar=
OnCalendar=*-*-* $2
RandomizedDelaySec=15m
Persistent=true
EOF
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    reboot_at=
    while [ $# -gt 0 ]; do
        case $1 in
            --auto-updates-reboot-at) [ $# -ge 2 ] || fail "--auto-updates-reboot-at needs a value."; reboot_at=$2; shift 2 ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            *) fail "Unknown option: $1. Usage: $usage" ;;
        esac
    done

    [ "$(id -u)" -eq 0 ] || fail "Run this script as root (use sudo)."
    grep -Eq '^ID="?ubuntu"?$' /etc/os-release || fail "This script is for Ubuntu only."
    debug "OS: $(sed -n 's/^PRETTY_NAME=//p' /etc/os-release | tr -d '"')."
    check_given check_time "$reboot_at"
    [ -n "$reboot_at" ] || { ask "Time to restart when an update needs it, such as 03:30. Leave empty for never" '' check_time; reboot_at=$answer; }
    reboot=false
    [ -z "$reboot_at" ] || reboot=true
    debug "Restart time: ${reboot_at:-never}."

    log "Installing unattended-upgrades."
    DEBIAN_FRONTEND=noninteractive apt-get update </dev/null
    DEBIAN_FRONTEND=noninteractive apt-get install -y unattended-upgrades </dev/null

    # This file is read after the packaged settings, so those stay untouched.
    cat > /etc/apt/apt.conf.d/52auto-updates <<EOF
// Written by auto-updates.sh. Running it again replaces this file.
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
Unattended-Upgrade::Allowed-Origins {
    "\${distro_id}:\${distro_codename}-updates";
};
Unattended-Upgrade::Remove-Unused-Dependencies "true";
Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";
Unattended-Upgrade::Automatic-Reboot "$reboot";
Unattended-Upgrade::Automatic-Reboot-Time "${reboot_at:-03:30}";
EOF
    apt-config dump >/dev/null || fail "Apt did not accept /etc/apt/apt.conf.d/52auto-updates."
    debug "Wrote /etc/apt/apt.conf.d/52auto-updates."

    set_timer apt-daily.timer 02:00
    set_timer apt-daily-upgrade.timer 03:00
    systemctl daemon-reload
    systemctl enable --quiet unattended-upgrades apt-daily.timer apt-daily-upgrade.timer
    systemctl restart unattended-upgrades apt-daily.timer apt-daily-upgrade.timer
    systemctl list-timers 'apt-daily*' --no-pager

    if [ "$reboot" = true ]; then
        success "The server restarts at $reboot_at when an update needs it."
    else
        warn "The server does not restart by itself."
    fi
}

main "$@"
