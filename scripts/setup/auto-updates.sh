#!/bin/sh
# Turns on daily automatic updates at 03:00, server time. The system restarts 20 minutes after the update, only when an update needs it.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/auto-updates.sh | sudo sh -s -- [--auto-updates-reboot-at <hour>:<minute> | --auto-updates-reboot-after <minuteCount> | --auto-updates-no-reboot] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.8.5'
title='Automatic updates setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Turns on daily automatic updates at 03:00, server time. The system restarts 20 minutes after the update, only when an update needs it.'
usage='auto-updates.sh [--auto-updates-reboot-at <hour>:<minute> | --auto-updates-reboot-after <minuteCount> | --auto-updates-no-reboot] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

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

set_timer() {
    run mkdir -p "/etc/systemd/system/$1.d"
    show_write "/etc/systemd/system/$1.d/override.conf"
    cat > "/etc/systemd/system/$1.d/override.conf" <<EOF
# Written by auto-updates.sh from $repo
# Running it again replaces this file.
[Timer]
OnCalendar=
OnCalendar=*-*-* $2
RandomizedDelaySec=15m
Persistent=true
EOF
}

# Usage: start_timers TIMER... Loads the new times without starting an update now.
# With Persistent=true, systemd starts a timer at once when its last run was before the last planned time. It checks this
# on a reload and on a start. So the timers are stopped during the reload, and the stamp then says that they ran just now.
start_timers() {
    # A timer that is new to this system cannot be stopped yet.
    run systemctl stop "$@" 2>/dev/null || true
    run systemctl daemon-reload
    run systemctl enable --quiet "$@"
    run mkdir -p /var/lib/systemd/timers
    for timer_name in "$@"; do run touch "/var/lib/systemd/timers/stamp-$timer_name"; done
    run systemctl start "$@"
    show_read systemctl list-timers "$@" --no-pager
    systemctl list-timers "$@" --no-pager
}

# Debian, Ubuntu and Kali.
updates_apt() {
    log "Installing unattended-upgrades."
    install_packages unattended-upgrades

    # The packaged settings already allow security updates. These lines add the other updates of the system itself.
    os_id=$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"')
    # shellcheck disable=SC2016 # Apt fills these in, not the shell.
    case $os_id in
        debian) origins='Origins-Pattern { "origin=Debian,codename=${distro_codename}-updates"; }' ;;
        kali) origins='Origins-Pattern { "origin=Kali"; }' ;;
        *) origins='Allowed-Origins { "${distro_id}:${distro_codename}-updates"; }' ;;
    esac
    debug "System ID: $(quoted "$os_id"). Updates next to the security ones come from: $origins"
    if [ -f /etc/apt/apt.conf.d/52auto-updates ]; then debug "The settings file of an earlier run is replaced."; else debug "There is no settings file of an earlier run."; fi

    # This file is read after the packaged settings, so those stay untouched.
    # Automatic-Reboot-Time goes to the shutdown command as it is, after the updates are in.
    show_write /etc/apt/apt.conf.d/52auto-updates
    cat > /etc/apt/apt.conf.d/52auto-updates <<EOF
// Written by auto-updates.sh from $repo
// Running it again replaces this file.
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
Unattended-Upgrade::$origins;
Unattended-Upgrade::Remove-Unused-Dependencies "true";
Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";
Unattended-Upgrade::Automatic-Reboot "$reboot";
Unattended-Upgrade::Automatic-Reboot-Time "${reboot_when:-+20}";
EOF
    show_read apt-config dump
    apt-config dump >/dev/null || fail "Apt did not accept /etc/apt/apt.conf.d/52auto-updates."

    set_timer apt-daily.timer 02:00
    set_timer apt-daily-upgrade.timer 03:00
    start_timers apt-daily.timer apt-daily-upgrade.timer
    run systemctl enable --quiet unattended-upgrades
    run systemctl restart unattended-upgrades
}

# Fedora and RHEL-like systems.
updates_dnf() {
    log "Installing dnf-automatic."
    # Fedora with dnf 5 installs dnf5-plugin-automatic for this name.
    run dnf install -y dnf-automatic </dev/null
    timer=dnf-automatic.timer
    if systemctl cat dnf5-automatic.timer >/dev/null 2>&1; then
        timer=dnf5-automatic.timer
    elif [ "$reboot" = true ] && ! grep -qs when-needed /usr/lib/python3*/site-packages/dnf/automatic/main.py; then
        warn "The dnf-automatic of this system is too old to restart it."
        reboot=false
    fi
    debug "Timer of dnf-automatic on this system: '$timer'. Restart when needed: $reboot."

    dnf_file=/etc/dnf/automatic.conf
    # Only the start of the line counts, as earlier versions wrote no address behind it.
    if [ -f "$dnf_file" ] && ! head -n 1 "$dnf_file" | grep -q '^# Written by auto-updates\.sh'; then
        backup="$dnf_file.$(state_stamp).bak"
        run cp -p "$dnf_file" "$backup"
        warn "Old '$dnf_file' saved as '$backup'."
    elif [ -f "$dnf_file" ]; then
        debug "'$dnf_file' is from an earlier run of this script, so no copy of it is saved."
    else
        debug "There is no '$dnf_file' yet, so no copy is saved."
    fi
    show_write "$dnf_file"
    # The timer already waits a random time. Without random_sleep = 0, dnf 4 adds up to 5 minutes to that.
    {
        printf '# Written by auto-updates.sh from %s\n# Running it again replaces this file.\n' "$repo"
        printf '[commands]\nupgrade_type = default\nrandom_sleep = 0\ndownload_updates = yes\napply_updates = yes\n'
        [ "$reboot" = false ] || printf 'reboot = when-needed\nreboot_command = shutdown -r %s\n' "$reboot_when"
        printf '\n[emitters]\nemit_via = stdio\n'
    } > "$dnf_file"

    set_timer "$timer" 03:00
    start_timers "$timer"
}

# Arch has no package for this, so it gets a service and a timer of its own.
updates_pacman() {
    log "Adding a service and a timer for daily updates."
    update='/usr/bin/pacman -Syu --noconfirm'
    # A kernel update removes the modules of the running kernel. A container never had them, so it never restarts.
    # In a service file, $$ stands for one $.
    [ "$reboot" = false ] || update="/bin/sh -c 'kernel=/usr/lib/modules/\$\$(uname -r)/kernel; had=0; [ ! -d \"\$\$kernel\" ] || had=1; $update || exit 1; [ \"\$\$had\" = 0 ] || [ -d \"\$\$kernel\" ] || shutdown -r $reboot_when'"
    show_write /etc/systemd/system/auto-updates.service
    cat > /etc/systemd/system/auto-updates.service <<EOF
# Written by auto-updates.sh from $repo
# Running it again replaces this file.
[Unit]
Description=Install all updates
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=$update
EOF
    show_write /etc/systemd/system/auto-updates.timer
    cat > /etc/systemd/system/auto-updates.timer <<EOF
# Written by auto-updates.sh from $repo
# Running it again replaces this file.
[Unit]
Description=Install all updates every day

[Timer]
OnCalendar=*-*-* 03:00
RandomizedDelaySec=15m
Persistent=true

[Install]
WantedBy=timers.target
EOF
    start_timers auto-updates.timer
    warn "Updates on Arch sometimes need a step by hand. Read https://archlinux.org/news/ and check: journalctl -u auto-updates"
}

check_minutes() {
    in_range "$1" 1 1440 || printf "Not a number of minutes: '%s'. Use a whole number from 1 to 1440.\n" "$1"
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    reboot=
    reboot_at=
    reboot_after=
    # What the shutdown command gets: a clock time such as 03:45, which is the next one that comes, or +20 for 20 minutes.
    reboot_when=
    while [ $# -gt 0 ]; do
        case $1 in
            --auto-updates-reboot-at) [ $# -ge 2 ] || fail "--auto-updates-reboot-at needs a value."; reboot_at=$2; shift 2 ;;
            --auto-updates-reboot-after) [ $# -ge 2 ] || fail "--auto-updates-reboot-after needs a value."; reboot_after=$2; shift 2 ;;
            --auto-updates-no-reboot) reboot=false; shift ;;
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

    case "${reboot_at:+x}${reboot_after:+x}${reboot:+x}" in
        xx*) fail "--auto-updates-reboot-at, --auto-updates-reboot-after and --auto-updates-no-reboot cannot be used together. Use only one of them." ;;
    esac
    check_given check_time "$reboot_at"
    check_given check_minutes "$reboot_after"
    if [ -z "$reboot_at$reboot_after$reboot" ]; then
        by_clock='At a clock time'
        by_minutes='Some minutes after the update has finished'
        restart_now=y when_now=$by_minutes at_now=03:45 after_now=20
        earlier_file=
        # The defaults are what an earlier run set.
        for file in /etc/apt/apt.conf.d/52auto-updates /etc/dnf/automatic.conf /etc/systemd/system/auto-updates.service; do
            can_ask && grep -qs 'Written by auto-updates.sh' "$file" || continue
            time_now=$(sed -n "s/.*Automatic-Reboot-Time \"\(.*\)\".*/\1/p; s/.*shutdown -r \([^ ']*\).*/\1/p" "$file")
            ! grep -q 'Automatic-Reboot "false"' "$file" || time_now=
            earlier_file=$file
            debug "Restart time that an earlier run set in '$file': $(quoted "$time_now"). It is the default, and $none_text means no restart."
            case $time_now in
                '') restart_now=n ;;
                +*) when_now=$by_minutes after_now=${time_now#+} ;;
                *) when_now=$by_clock at_now=$time_now ;;
            esac
        done
        [ -n "$earlier_file" ] || ! can_ask || debug "Found no settings of an earlier run, so the usual defaults are used."
        ask_yes "Restart if an update needs it, at a time you choose next? Apps then stop for a short time" "$restart_now"
        if [ "$answer" -eq 0 ]; then
            reboot=false
        else
            choose "When to restart if an update needs it" "$when_now" "$(printf '%s\t%s\n' "$by_minutes" "$by_minutes" "$by_clock" "$by_clock")" 'When'
            if [ "$answer" = "$by_clock" ]; then
                ask "Time to restart if an update needs it, in '$(date +%Z)' time" "$at_now" check_time
                reboot_at=$answer
            else
                ask "Minutes to wait after the update, from 1 to 1440" "$after_now" check_minutes
                reboot_after=$answer
            fi
        fi
    elif [ -n "$reboot_at" ]; then
        from_flag "Restart if an update needs it" --auto-updates-reboot-at yes
        from_flag "Time to restart" --auto-updates-reboot-at "$reboot_at"
    elif [ -n "$reboot_after" ]; then
        from_flag "Restart if an update needs it" --auto-updates-reboot-after yes
        from_flag "Minutes to wait after the update" --auto-updates-reboot-after "$reboot_after"
    else
        from_flag "Restart if an update needs it" --auto-updates-no-reboot no
    fi
    if [ "$reboot" != false ]; then
        reboot=true
        reboot_when=${reboot_at:-+$reboot_after}
    fi
    debug "Restart when needed: $reboot. Time for the shutdown command: ${reboot_when:-$none_text}."

    if command -v apt-get >/dev/null 2>&1; then
        updates_apt
    elif command -v dnf >/dev/null 2>&1; then
        updates_dnf
    else
        updates_pacman
    fi

    if [ "$reboot" = true ]; then
        reboot_text="at '$reboot_at'"
        [ -n "$reboot_at" ] || reboot_text="'$reboot_after' min after the update has finished"
        success "Updates install every day at 03:00. The system restarts $reboot_text, only when an update needs it."
        log "To stop a planned restart, run: sudo shutdown -c"
    else
        warn "The system does not restart by itself. Some updates only work after a restart."
    fi
    ! command -v apt-get >/dev/null 2>&1 ||
        warn "Packages from added sources, such as Docker or Cloudflared, do not update by themselves. For those, run: sudo apt update && sudo apt upgrade"
}

main "$@"
