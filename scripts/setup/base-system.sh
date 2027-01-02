#!/bin/sh
# Updates the system, installs basic tools and turns on time sync.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/base-system.sh | sudo sh -s -- [--timezone <area>/<city>] [--no-system-update] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.9.0'
title='Base system setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Updates the system, installs basic tools and turns on time sync.'
usage='base-system.sh [--timezone <area>/<city>] [--no-system-update] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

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

# Keeps settings files you changed when a package ships a new version of them.
apt_get() {
    run env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 \
        -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@" </dev/null
}

# Usage: install_tools PACKAGE... One at a time, so one that this system does not offer does not stop the others or the script.
# With --no-system-update, one that is there already stays as it is.
install_tools() {
    for tool in "$@"; do
        if [ "$no_system_update" -eq 1 ]; then
            new_packages "$tool" && [ -n "$packages_new" ] || continue
        fi
        if command -v apt-get >/dev/null 2>&1; then
            apt_get install -y "$tool"
        elif command -v dnf >/dev/null 2>&1; then
            run dnf install -y "$tool" </dev/null
        else
            run pacman -S --needed --noconfirm "$tool" </dev/null
        fi || warn "Could not install '$tool'. Going on without it."
    done
}

check_timezone() {
    # Some systems leave their own current zone out of the list.
    [ -z "$1" ] || [ "$1" = "$current" ] || timedatectl list-timezones | grep -Fxq -e "$1" ||
        printf "Not a time zone: '%s'. Use one such as Europe/London. List them with: timedatectl list-timezones\n" "$1"
}

# Looks at the time sync of this machine, and sets $time_sync:
#   container  the host keeps the time
#   on         systemd has it on
#   other      another program does it, $time_program
#   off        it was turned off on purpose, $time_program
#   new        it was just never on
# Turned off on purpose means: its service is masked, which only a person does, or it is off now but has run here before. A program for
# the time leaves a file when it runs, so without that file it was never on.
look_at_time_sync() {
    time_sync=new time_program='' time_masked=
    if systemd-detect-virt --container --quiet; then time_sync=container; return 0; fi
    show_read timedatectl show --property=NTP --value
    if [ "$(timedatectl show --property=NTP --value)" = yes ]; then time_sync=on; return 0; fi
    for time_service in chrony chronyd ntpsec ntp ntpd openntpd systemd-timesyncd; do
        time_runs=$(systemctl is-active "$time_service.service" 2>/dev/null) || :
        time_boot=$(systemctl is-enabled "$time_service.service" 2>/dev/null) || :
        debug "Time program '$time_service': now $(quoted "$time_runs"), at boot $(quoted "$time_boot")."
        if [ "$time_runs" = active ]; then time_sync=other time_program=$time_service; return 0; fi
        case $time_service in
            chrony*) set -- /var/lib/chrony/drift /var/lib/chrony/chrony.drift ;;
            systemd-timesyncd) set -- /var/lib/systemd/timesync/clock /var/lib/private/systemd/timesync/clock ;;
            *) continue ;;
        esac
        if [ "$time_boot" = masked ]; then
            time_masked="$time_masked${time_masked:+ }$time_service.service"
        elif [ "$time_boot" != disabled ] || { [ ! -e "$1" ] && [ ! -e "$2" ]; }; then
            continue
        fi
        time_sync=off time_program=$time_service
    done
}

# Asks for all that no option gave.
questions() {
    if [ -z "$timezone" ]; then
        ask "Time zone, such as Europe/London" "$current" check_timezone
        [ "$answer" = "$current" ] || timezone=$answer
    else
        from_flag "Time zone" --timezone "$timezone"
    fi
    if [ "$time_sync" = off ]; then
        ask_yes "Time sync with '$time_program' was turned off on this machine. Turn it on again?" n
        [ "$answer" -eq 0 ] || time_sync=new
    fi
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    timezone=
    while [ $# -gt 0 ]; do
        case $1 in
            --timezone) [ $# -ge 2 ] || fail "--timezone needs a value."; timezone=$2; shift 2 ;;
            --no-system-update) no_system_update=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    machine_packages "this script supports apt, dnf and pacman. None of them was found." apt-get dnf pacman
    machine_end

    show_read timedatectl show --property=Timezone --value
    current=$(timedatectl show --property=Timezone --value || true)
    debug "Time zone now: $(quoted "$current"). It is the default."
    check_given check_timezone "$timezone"
    look_at_time_sync
    debug "Time sync: '$time_sync', program: $(quoted "$time_program")."
    back_run questions 'timezone time_sync'

    debug "Time zone: ${timezone:-unchanged}."
    if [ "$no_system_update" -eq 1 ]; then
        log "The system update is skipped, because of --no-system-update. Installing only the basic tools that are missing."
    else
        log "Updating the system and installing basic tools."
    fi
    if command -v apt-get >/dev/null 2>&1; then
        debug "Package manager: apt-get."
        update_packages
        set -- sudo vim iputils-ping curl wget gnupg ca-certificates
        if [ "$no_system_update" -eq 1 ]; then
            install_tools "$@"
        else
            apt_get full-upgrade -y
            apt_get install -y "$@"
        fi
        dig_package=bind9-dnsutils
    elif command -v dnf >/dev/null 2>&1; then
        debug "Package manager: dnf."
        # Without curl: it is there already, and its package clashes with curl-minimal on RHEL-like systems.
        set -- sudo vim-enhanced iputils wget gnupg2 ca-certificates
        if [ "$no_system_update" -eq 1 ]; then
            install_tools "$@"
        else
            run dnf upgrade --refresh -y </dev/null
            run dnf install -y "$@" </dev/null
        fi
        dig_package=bind-utils
    else
        debug "Package manager: pacman."
        set -- sudo vim iputils curl wget gnupg ca-certificates
        if [ "$no_system_update" -eq 1 ]; then
            install_tools "$@"
        else
            run pacman -Syu --needed --noconfirm "$@" </dev/null
        fi
        dig_package=bind
    fi
    log "Installing more tools."
    # RHEL-like systems only have htop in EPEL.
    enable_epel optional
    install_tools htop unzip jq rsync tmux "$dig_package"

    # A container takes its clock from the host.
    if [ "$time_sync" = container ]; then
        log "This is a container, so its host keeps the time. Skipping time sync."
    elif [ "$time_sync" = on ]; then
        log "Time sync is already on."
    elif [ "$time_sync" = other ]; then
        log "'$time_program' keeps the time of this machine. That stays as it is."
    elif [ "$time_sync" = off ]; then
        log "Time sync was turned off on this machine. It stays off. To turn it on, run: ${time_masked:+sudo systemctl unmask $time_masked && }sudo timedatectl set-ntp true"
    else
        debug "This is not a container, and time sync is off now."
        # The names have no spaces, so splitting them is safe.
        # shellcheck disable=SC2086
        [ -z "$time_masked" ] || run systemctl unmask $time_masked
        time_on=1
        if ! run timedatectl set-ntp true 2>/dev/null; then
            log "No time sync service found. Installing one."
            if command -v apt-get >/dev/null 2>&1; then
                install_tools systemd-timesyncd
            elif command -v dnf >/dev/null 2>&1; then
                install_tools chrony
            fi
            # It reads the list of time programs only when it starts, and it still runs from the first try. The next call starts it again.
            run systemctl stop systemd-timedated || :
            run timedatectl set-ntp true || time_on=0
        fi
        if [ "$time_on" -eq 1 ]; then success "Time sync turned on."; else warn "Could not turn time sync on. Going on without it."; fi
    fi

    if [ -n "$timezone" ]; then
        run timedatectl set-timezone "$timezone"
        success "Time zone set to '$timezone'."
    else
        debug "The time zone stays as it is, as no other one was chosen."
    fi

    # A container uses the kernel of its host.
    if [ "$no_system_update" -eq 1 ]; then debug "No restart is needed for a new kernel, as the system was not updated."; elif systemd-detect-virt --container --quiet; then debug "No restart is needed for a new kernel, as a container uses the one of its host."; else warn "Restart the system if a new kernel was installed."; fi
}

main "$@"
