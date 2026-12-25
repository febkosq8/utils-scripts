#!/bin/sh
# Updates the system, installs basic tools and turns on time sync.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/base-system.sh | sudo sh -s -- [--timezone AREA/CITY] [--defaults] [--verbose] [--state-dir DIR]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.2.0'
title='Base system setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Updates the system, installs basic tools and turns on time sync.'
usage='base-system.sh [--timezone AREA/CITY] [--defaults] [--verbose] [--state-dir DIR] [--help]'

# The name in the log lines and of the state file.
state_script='base-system'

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

# Keeps settings files you changed when a package ships a new version of them.
apt_get() {
    DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 \
        -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@" </dev/null
}

check_timezone() {
    # Some systems leave their own current zone out of the list.
    [ -z "$1" ] || [ "$1" = "$current" ] || timedatectl list-timezones | grep -Fxq -e "$1" ||
        printf 'Not a time zone: %s. Use one such as Europe/London. List them with: timedatectl list-timezones\n' "$1"
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    timezone=
    while [ $# -gt 0 ]; do
        case $1 in
            --timezone) [ $# -ge 2 ] || fail "--timezone needs a value."; timezone=$2; shift 2 ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            *) fail "Unknown option: $1. Usage: $usage" ;;
        esac
    done

    [ "$(id -u)" -eq 0 ] || fail "Run this script as root (use sudo)."
    current=$(timedatectl show --property=Timezone --value || true)
    check_given check_timezone "$timezone"
    if [ -z "$timezone" ]; then
        ask "Time zone, such as Europe/London" "$current" check_timezone
        [ "$answer" = "$current" ] || timezone=$answer
    fi

    debug "Time zone: ${timezone:-unchanged}."
    log "Updating the system and installing basic tools."
    if command -v apt-get >/dev/null 2>&1; then
        debug "Package manager: apt-get."
        apt_get update
        apt_get full-upgrade -y
        apt_get install -y sudo vim iputils-ping curl wget gnupg ca-certificates
    elif command -v dnf >/dev/null 2>&1; then
        debug "Package manager: dnf."
        dnf upgrade --refresh -y </dev/null
        dnf install -y sudo vim-enhanced iputils curl wget gnupg2 ca-certificates </dev/null
    elif command -v pacman >/dev/null 2>&1; then
        debug "Package manager: pacman."
        pacman -Syu --needed --noconfirm sudo vim iputils curl wget gnupg ca-certificates </dev/null
    else
        fail "This script supports apt, dnf and pacman. None of them was found."
    fi

    # A container takes its clock from the host.
    if systemd-detect-virt --container --quiet; then
        warn "This is a container, so its host keeps the time. Skipping time sync."
    elif [ "$(timedatectl show --property=NTP --value)" = yes ]; then
        log "Time sync is already on."
    else
        if ! timedatectl set-ntp true 2>/dev/null; then
            log "No time sync service found. Installing one."
            if command -v apt-get >/dev/null 2>&1; then
                apt_get install -y systemd-timesyncd
            elif command -v dnf >/dev/null 2>&1; then
                dnf install -y chrony </dev/null
            fi
            timedatectl set-ntp true
        fi
        success "Time sync turned on."
    fi

    if [ -n "$timezone" ]; then
        timedatectl set-timezone "$timezone"
        success "Time zone set to $timezone."
    fi

    warn "Restart the system if a new kernel was installed."
}

main "$@"
