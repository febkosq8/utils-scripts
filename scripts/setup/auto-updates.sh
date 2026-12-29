#!/bin/sh
# Turns on daily automatic updates at 03:00, server time. The system restarts 20 minutes after the update, only when an update needs it.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/auto-updates.sh | sudo sh -s -- [--auto-updates-reboot-at <hour>:<minute> | --auto-updates-reboot-after <minuteCount> | --auto-updates-no-reboot] [--uninstall] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.11.0'
title='Automatic updates setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Turns on daily automatic updates at 03:00, server time. The system restarts 20 minutes after the update, only when an update needs it.'
usage='auto-updates.sh [--auto-updates-reboot-at <hour>:<minute> | --auto-updates-reboot-after <minuteCount> | --auto-updates-no-reboot] [--uninstall] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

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

# Usage: is_no VALUE. Succeeds for each word that apt takes as a no.
is_no() {
    case $(printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]') in no|false|without|off|disable|0) return 0 ;; esac
    return 1
}

# Usage: apt_value NAME. Prints the value of Unattended-Upgrade::NAME that is in force, from $apt_now. Apt takes a name in any case.
apt_value() {
    printf '%s\n' "$apt_now" | awk -v name="Unattended-Upgrade::$1" '
        tolower($1) == tolower(name) { sub(/^[^ ]+ "/, ""); sub(/";$/, ""); value = $0 }
        END { print value }'
}

# Reads the settings in force on apt systems. The file of the package has all of these behind //, so a value here was set on purpose. Only
# its list of sources is in use, and that one has just the security updates. So the list counts only when the file was changed, or
# when another file has one.
settings_apt() {
    show_read apt-config dump
    apt_now=$(apt-config dump 2>/dev/null) || debug "Apt could not show its settings, so the usual defaults are used."
    time_now=$(apt_value Automatic-Reboot-Time)
    value_now=$(apt_value Automatic-Reboot)
    if [ -z "$value_now" ]; then
        :
    elif is_no "$value_now"; then
        restart_now=n
    else
        # Without a time, unattended-upgrades restarts at once.
        restart_now=y time_now=${time_now:-now}
    fi
    debug "In force in apt: Automatic-Reboot $(quoted "$value_now"), Automatic-Reboot-Time $(quoted "$time_now")."

    unused_packages=true unused_kernels=true
    ! is_no "$(apt_value Remove-Unused-Dependencies)" || unused_packages=false
    ! is_no "$(apt_value Remove-Unused-Kernel-Packages)" || unused_kernels=false
    [ "$unused_packages$unused_kernels" = truetrue ] ||
        log "Your apt settings say no to removing unused packages or kernels. That stays as it is."
    debug "Remove unused packages: $unused_packages. Remove unused kernels: $unused_kernels. Only a no in the apt settings turns one off."

    # Prints normal when a source in the list has the normal updates, and security when none has.
    sources_now=$(printf '%s\n' "$apt_now" | awk '
        { line = tolower($0) }
        line ~ /^unattended-upgrade::(allowed-origins|origins-pattern)::/ {
            kind = kind == "normal" || line ~ /-updates|"\*:|(origin|o|site)=(\*|kali)/ ? "normal" : "security"
        }
        END { print kind }')
    package_settings=/etc/apt/apt.conf.d/50unattended-upgrades
    package_copy=/usr/share/unattended-upgrades/50unattended-upgrades
    sources_from=
    for file in /etc/apt/apt.conf /etc/apt/apt.conf.d/*; do
        case ${file##*/} in
            50unattended-upgrades) [ -f "$package_copy" ] && ! cmp -s "$package_settings" "$package_copy" || continue ;;
            52auto-updates|apt.conf) ;;
            *.conf) ;;
            # Apt does not read a file with another end, such as .bak.
            *.*) continue ;;
        esac
        # Our own file leaves the list out when only security updates were wanted.
        [ "${file##*/}" != 52auto-updates ] || [ ! -f "$file" ] || sources_from=$file
        ! grep -Eiqs '^[[:space:]]*Unattended-Upgrade::(Allowed-Origins|Origins-Pattern)' "$file" || sources_from=$file
    done
    [ "$sources_now" != security ] || [ -z "$sources_from" ] || security_only=1
    debug "Updates in force: $(quoted "$sources_now"). File that chose them: $(quoted "$sources_from"). The untouched file of the package does not count."
}

# Usage: dnf_value KEY. Prints the value of KEY in the [commands] of $dnf_file, without quotes around it.
dnf_value() {
    awk -v key="$1" '
        /^[ \t]*\[/ { in_commands = /^[ \t]*\[commands\]/; next }
        in_commands && match($0, /=/) {
            name = substr($0, 1, RSTART - 1)
            gsub(/[ \t]/, "", name)
            if (name != key) next
            value = substr($0, RSTART + 1)
            gsub(/^[ \t]+|[ \t]+$/, "", value)
            if (value ~ /^".*"$/) value = substr(value, 2, length(value) - 2)
        }
        END { print value }' "$dnf_file"
}

# Reads the settings in force on dnf systems.
settings_dnf() {
    if [ ! -f "$dnf_file" ]; then
        debug "There is no '$dnf_file', so the usual defaults are used."
        return 0
    fi
    dnf_ours=0
    ! is_managed "$dnf_file" || dnf_ours=1
    show_read rpm -Vf "$dnf_file"
    # rpm shows a 5 as the third sign when the text of a file is not the one of its package.
    if [ "$dnf_ours" -eq 0 ] && rpm -qf "$dnf_file" >/dev/null 2>&1 && ! rpm -Vf "$dnf_file" 2>/dev/null | grep -q "^..5.* $dnf_file\$"; then
        debug "'$dnf_file' is the untouched file of the package, so nothing in it counts as chosen."
        return 0
    fi
    # Everything below [commands], such as mail settings, and what you added below our end line. Without the empty lines before it, as
    # they would add up.
    dnf_sections=$(awk -v end="$(fus_end 'automatic updates')" '
        $0 == end { other = 1; next }
        /^[ \t]*\[/ { other = !/^[ \t]*\[commands\]/ }
        other && (NF || shown) { print; shown = 1 }' "$dnf_file")
    [ "$(dnf_value upgrade_type)" != security ] || security_only=1
    value_now=$(dnf_value reboot)
    command_now=$(dnf_value reboot_command)
    case $value_now in
        when-needed|when-changed) restart_now=y ;;
        never) restart_now=n ;;
        # An earlier run of this script writes no such line for no restart.
        '') [ "$dnf_ours" -eq 0 ] || restart_now=n ;;
    esac
    time_now=$(printf '%s\n' "$command_now" | sed -n 's/^[^ ]*shutdown -r \([^ ]*\).*/\1/p')
    if [ -n "$time_now" ]; then
        command_now=
    elif [ -n "$command_now" ]; then
        time_now=$command_now
    elif [ "$restart_now" = y ]; then
        # What dnf-automatic does without a command.
        time_now=+5
    fi
    [ "$value_now" != when-changed ] || dnf_reboot=when-changed
    debug "In force in '$dnf_file': reboot $(quoted "$value_now"), restart time or command $(quoted "$time_now"), only security updates: $security_only."
}

# Reads the settings in force on Arch, from a service with the name of ours.
settings_pacman() {
    if [ ! -f "$arch_service" ]; then
        debug "There is no '$arch_service', so the usual defaults are used."
        log "This adds a timer of its own. If you have another timer that installs updates, turn that one off."
        return 0
    fi
    time_now=$(sed -n "s/^Exec.*shutdown -r \([^ '\"]*\).*/\1/p" "$arch_service" | tail -n 1)
    if [ -n "$time_now" ] || grep -Eq '^Exec.*(shutdown|reboot)' "$arch_service"; then restart_now=y; else restart_now=n; fi
    debug "In force in '$arch_service': restart '$restart_now', time $(quoted "$time_now")."
}

# Usage: save_copy FILE. Saves a copy of a FILE that this script did not write, before it is replaced.
save_copy() {
    if [ ! -f "$1" ]; then
        debug "There is no '$1' yet, so no copy is saved."
    elif is_managed "$1"; then
        debug "'$1' is from an earlier run of this script, so no copy of it is saved."
    else
        backup="$1.$(state_stamp).bak"
        run cp -p "$1" "$backup"
        warn "Old '$1' saved as '$backup'."
    fi
}

# Usage: read_timer TIMER TIME. Sets $timer_lines to the OnCalendar and RandomizedDelaySec lines for TIMER, and $updates_when to words for
# them. When a file in /etc sets the time of TIMER, that time and its delay stay. Else it is every day at TIME.
read_timer() {
    timer_times='' timer_delay=''
    show_read systemctl show "$1" -p FragmentPath -p DropInPaths -p TimersCalendar -p RandomizedDelayUSec
    timer_shown=$(systemctl show "$1" -p FragmentPath -p DropInPaths -p TimersCalendar -p RandomizedDelayUSec 2>/dev/null) || :
    if printf '%s\n' "$timer_shown" | grep -Eq "^(FragmentPath|DropInPaths)=(.* )?/etc/systemd/system/$1"; then
        # Such as TimersCalendar={ OnCalendar=*-*-* 03:00:00 ; next_elapse=... }, with a line for each time. The seconds go when they are 00.
        timer_times=$(printf '%s\n' "$timer_shown" |
            sed -n 's/^TimersCalendar={ OnCalendar=\(.*\) ; next_elapse=.*/\1/p' | sed 's/^\(\*-\*-\* [0-9]*:[0-9]*\):00$/\1/')
        timer_delay=$(printf '%s\n' "$timer_shown" | sed -n 's/^RandomizedDelayUSec=//p')
    fi
    debug "Time of '$1' that a file in /etc sets: $(quoted "$timer_times"), with a delay of $(quoted "$timer_delay"). With $none_text, it becomes '$2'."
    [ -n "$timer_times" ] || { timer_times="*-*-* $2" timer_delay=15min; }
    timer_lines="$(printf '%s\n' "$timer_times" | sed 's/^/OnCalendar=/')
RandomizedDelaySec=${timer_delay:-15min}"
    updates_when=$(printf '%s\n' "$timer_times" | sed -n 's/^\*-\*-\* \([0-9]*:[0-9]*\)$/\1/p')
    if [ "$timer_times" = "*-*-* $updates_when" ]; then updates_when="every day at '$updates_when'"; else updates_when="at these times: $(quoted "$timer_times")"; fi
    [ "$timer_times" = "*-*-* $2" ] || log "The timer '$1' runs $updates_when now. That stays as it is."
}

# Usage: set_timer TIMER TIME.
set_timer() {
    read_timer "$1" "$2"
    save_copy "/etc/systemd/system/$1.d/override.conf"
    run mkdir -p "/etc/systemd/system/$1.d"
    show_write "/etc/systemd/system/$1.d/override.conf"
    cat > "/etc/systemd/system/$1.d/override.conf" <<EOF
$(fus_header 'time of automatic updates')
# Only the times stay as they are set here.
[Timer]
OnCalendar=
$timer_lines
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
    origins="Unattended-Upgrade::$origins;"
    [ "$security_only" -eq 0 ] || origins='// Only security updates, as this system had it that way.'
    if [ -f /etc/apt/apt.conf.d/52auto-updates ]; then debug "The settings file of an earlier run is replaced."; else debug "There is no settings file of an earlier run."; fi

    # This file is read after the packaged settings, so those stay untouched.
    # Automatic-Reboot-Time goes to the shutdown command as it is, after the updates are in.
    show_write /etc/apt/apt.conf.d/52auto-updates
    cat > /etc/apt/apt.conf.d/52auto-updates <<EOF
$(fus_header 'automatic updates' //)
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
$origins
Unattended-Upgrade::Remove-Unused-Dependencies "$unused_packages";
Unattended-Upgrade::Remove-Unused-Kernel-Packages "$unused_kernels";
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

    save_copy "$dnf_file"
    show_write "$dnf_file"
    upgrade_type=default
    [ "$security_only" -eq 0 ] || upgrade_type=security
    # The timer already waits a random time. Without random_sleep = 0, dnf 4 adds up to 5 minutes to that.
    {
        fus_start 'automatic updates'
        printf '[commands]\nupgrade_type = %s\nrandom_sleep = 0\ndownload_updates = yes\napply_updates = yes\n' "$upgrade_type"
        [ "$reboot" = false ] || printf 'reboot = %s\nreboot_command = %s\n' "$dnf_reboot" "${reboot_command:-shutdown -r $reboot_when}"
        fus_end 'automatic updates'
        printf '\n%s\n' "${dnf_sections:-[emitters]
emit_via = stdio}"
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
    read_timer auto-updates.timer 03:00
    save_copy "$arch_service"
    show_write "$arch_service"
    cat > "$arch_service" <<EOF
$(fus_header 'automatic updates')
[Unit]
Description=Install all updates
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=$update
EOF
    save_copy /etc/systemd/system/auto-updates.timer
    show_write /etc/systemd/system/auto-updates.timer
    cat > /etc/systemd/system/auto-updates.timer <<EOF
$(fus_header 'time of automatic updates')
# Only the times stay as they are set here.
[Unit]
Description=Install all updates every day

[Timer]
$timer_lines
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

# Asks for all that no option gave. The defaults are what is set on this machine now.
questions() {
    if [ "$security_only" -eq 1 ]; then
        ask_yes "Only security updates install by themselves now. Install the normal updates too?" n
        if [ "$answer" -eq 1 ]; then security_only=0; else log "Only security updates install by themselves. That stays as it is."; fi
    fi

    if [ -z "$reboot_at$reboot_after$reboot" ]; then
        by_clock='At a clock time'
        by_minutes='Some minutes after the update has finished'
        by_now=
        when_now=$by_minutes at_now=03:45 after_now=20
        case $time_now in
            '') debug "No restart time is set on this machine, so the default is '$after_now' minutes after the update." ;;
            +*) if [ -z "$(check_minutes "${time_now#+}")" ]; then after_now=${time_now#+}; else by_now="As it is set now: '$time_now'"; fi ;;
            *) if [ -z "$(check_time "$time_now")" ]; then when_now=$by_clock at_now=$time_now; else by_now="As it is set now: '$time_now'"; fi ;;
        esac
        when_now=${by_now:-$when_now}
        debug "Default for a restart: '${restart_now:-y}', $(if [ -n "$restart_now" ]; then echo 'as it is set on this machine'; else echo 'as nothing on this machine sets it'; fi). When: $when_now."
        ask_yes "Restart if an update needs it, at a time you choose next? Apps then stop for a short time" "${restart_now:-y}"
        if [ "$answer" -eq 0 ]; then
            reboot=false
        else
            [ -z "$by_now" ] || set -- "$by_now" "$by_now"
            choose "When to restart if an update needs it" "$when_now" "$(printf '%s\t%s\n' "$by_minutes" "$by_minutes" "$by_clock" "$by_clock" "$@")" 'When'
            [ -z "$back" ] || return 0
            if [ -n "$by_now" ] && [ "$answer" = "$by_now" ]; then
                reboot_when=$time_now reboot_command=$command_now
                log "The restart time '$time_now' is none that this script sets itself. It stays as it is."
            elif [ "$answer" = "$by_clock" ]; then
                ask "Time to restart if an update needs it, in '$(date +%Z)' time" "$at_now" check_time
                reboot_at=$answer
            else
                ask "Minutes to wait after the update, from 1 to 1440" "$after_now" check_minutes
                reboot_after=$answer
            fi
        fi
    elif [ -n "$reboot_at" ]; then
        dnf_reboot=when-needed
        from_flag "Restart if an update needs it" --auto-updates-reboot-at yes
        from_flag "Time to restart" --auto-updates-reboot-at "$reboot_at"
    elif [ -n "$reboot_after" ]; then
        dnf_reboot=when-needed
        from_flag "Restart if an update needs it" --auto-updates-reboot-after yes
        from_flag "Minutes to wait after the update" --auto-updates-reboot-after "$reboot_after"
    else
        from_flag "Restart if an update needs it" --auto-updates-no-reboot no
    fi
}

# Usage: remove_ours FILE. Removes FILE when this script wrote it.
remove_ours() {
    if is_managed "$1"; then run rm -f "$1"; else debug "'$1' is missing or not from this script."; fi
}

# Turns off what this script turned on, and removes its files. The package stays.
uninstall() {
    off_text="Updates do not install by themselves anymore, also not the security updates. Install them yourself from now on."
    if command -v apt-get >/dev/null 2>&1; then
        remove_ours /etc/apt/apt.conf.d/52auto-updates
        # The system has these timers itself, so they stay on, with their own times.
        for timer in apt-daily.timer apt-daily-upgrade.timer; do remove_ours "/etc/systemd/system/$timer.d/override.conf"; done
        start_timers apt-daily.timer apt-daily-upgrade.timer
        # The user can have removed the package already.
        run systemctl try-restart unattended-upgrades || :
        show_read apt-config dump
        ! apt-config dump 2>/dev/null | grep -q '^APT::Periodic::Unattended-Upgrade "[1-9]' ||
            off_text="The settings of this script are removed. The system's own settings still install updates by themselves, mostly only the security updates."
    elif command -v dnf >/dev/null 2>&1; then
        for timer in dnf-automatic.timer dnf5-automatic.timer; do
            is_managed "/etc/systemd/system/$timer.d/override.conf" || continue
            stop_service "$timer"
            remove_ours "/etc/systemd/system/$timer.d/override.conf"
        done
        run systemctl daemon-reload
        dnf_start="# ${fus_mark}automatic updates - start" dnf_end=$(fus_end 'automatic updates')
        if grep -Fxqs -e "$dnf_start" "$dnf_file" && grep -Fxq -e "$dnf_end" "$dnf_file"; then
            run sed -i "/^$dnf_start\$/,/^$dnf_end\$/d" "$dnf_file"
            log "Our part of '$dnf_file' is removed. The rest of it stays."
        elif is_managed "$dnf_file"; then
            # An earlier version did not mark where its part ends.
            backup="$dnf_file.$(state_stamp).bak"
            run mv "$dnf_file" "$backup"
            log "'$dnf_file' is saved as '$backup'."
        fi
    else
        ! is_managed /etc/systemd/system/auto-updates.timer || stop_service auto-updates.timer
        remove_ours /etc/systemd/system/auto-updates.timer
        remove_ours "$arch_service"
        run systemctl daemon-reload
    fi
    warn "$off_text"
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    uninstall=0
    dnf_file=/etc/dnf/automatic.conf
    arch_service=/etc/systemd/system/auto-updates.service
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
    machine_packages "this script supports apt, dnf and pacman. None of them was found." apt-get dnf pacman
    machine_end
    [ "$uninstall" -eq 0 ] || { uninstall; return 0; }

    case "${reboot_at:+x}${reboot_after:+x}${reboot:+x}" in
        xx*) fail "--auto-updates-reboot-at, --auto-updates-reboot-after and --auto-updates-no-reboot cannot be used together. Use only one of them." ;;
    esac
    check_given check_time "$reboot_at"
    check_given check_minutes "$reboot_after"

    # What is set on this machine now, also by hand. These are the defaults of the questions.
    restart_now='' time_now='' command_now='' security_only=0 dnf_sections='' dnf_reboot=when-needed reboot_command=''
    if command -v apt-get >/dev/null 2>&1; then
        settings_apt
    elif command -v dnf >/dev/null 2>&1; then
        settings_dnf
    else
        settings_pacman
    fi
    back_run questions 'security_only reboot reboot_at reboot_after reboot_when reboot_command'
    if [ "$reboot" != false ]; then
        reboot=true
        reboot_when=${reboot_when:-${reboot_at:-+$reboot_after}}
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
        reboot_text="with '$reboot_when', as it was set before"
        [ -z "$reboot_at" ] || reboot_text="at '$reboot_at'"
        [ -z "$reboot_after" ] || reboot_text="'$reboot_after' min after the update has finished"
        reboot_if='only when an update needs it'
        [ "$dnf_reboot" = when-needed ] || reboot_if="after every update, as 'reboot = $dnf_reboot' was set before"
        success "Updates install $updates_when. The system restarts $reboot_text, $reboot_if."
        log "To stop a planned restart, run: sudo shutdown -c"
    else
        success "Updates install $updates_when."
        warn "The system does not restart by itself. Some updates only work after a restart."
    fi
    ! command -v apt-get >/dev/null 2>&1 ||
        warn "Packages from added sources, such as Docker or Cloudflared, do not update by themselves. For those, run: sudo apt update && sudo apt upgrade"
}

main "$@"
