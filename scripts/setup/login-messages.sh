#!/bin/sh
# Shows a warning banner before SSH login and a short system summary after it.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/login-messages.sh | sudo sh -s -- [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.5.1'
title='Login messages setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Shows a warning banner before SSH login and a short system summary after it.'
usage='login-messages.sh [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

files_url='https://github.com/febkosq8/utils-scripts/releases/latest/download'
banner_file=/etc/ssh/login-banner.txt
summary_file=/etc/ssh/sshrc
config_file=/etc/ssh/sshd_config.d/10-login-messages.conf

# The name in the log lines and of the state file.
state_script='login-messages'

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

# Usage: save_copy FILE DOWNLOAD. Saves a copy of FILE before DOWNLOAD replaces it, when the two differ.
save_copy() {
    if [ -f "$1" ] && ! cmp -s "$2" "$1"; then
        backup="$1.$(state_stamp).bak"
        run cp -p "$1" "$backup"
        warn "Old '$1' saved as '$backup'."
    elif [ -f "$1" ]; then
        debug "'$1' is the same as the download, so no copy of it is saved."
    else
        debug "There is no '$1' yet, so no copy is saved."
    fi
}

main() {
    load_shared common.sh
    state_start "$@"
    while [ $# -gt 0 ]; do
        case $1 in
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    [ "$machine_ok" -eq 0 ] || machine_sshd
    if [ "$machine_ok" -eq 1 ]; then
        machine_check "is there a folder for SSH settings"
        if [ -d /etc/ssh/sshd_config.d ]; then
            machine_passed "/etc/ssh/sshd_config.d is there."
        else
            machine_failed "/etc/ssh/sshd_config.d is missing. This script needs a newer OpenSSH setup."
        fi
    fi
    machine_end

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0
    for file in login-banner.txt login-summary.sh; do
        run curl -fsSL "$files_url/$file" -o "$work_dir/$file" || fail "Could not download '$file'."
        [ -s "$work_dir/$file" ] || fail "The downloaded '$file' is empty."
    done
    sh -n "$work_dir/login-summary.sh" || fail "The downloaded login-summary.sh is broken."
    debug "Both downloads have text in them, and the shell can read login-summary.sh."

    save_copy "$banner_file" "$work_dir/login-banner.txt"
    save_copy "$summary_file" "$work_dir/login-summary.sh"
    run install -m 644 "$work_dir/login-banner.txt" "$banner_file"
    run install -m 644 "$work_dir/login-summary.sh" "$summary_file"

    show_write "$config_file"
    cat > "$config_file" <<EOF
# Written by login-messages.sh from $repo
# Running it again replaces this file.
Banner $banner_file
PrintLastLog no
EOF
    run mkdir -p /run/sshd
    show_read sshd -t
    if ! sshd -t; then
        run rm -f "$config_file"
        fail "SSH did not accept the banner setting, so it was removed."
    fi
    debug "SSH accepts the settings."

    # Debian and Ubuntu call the service ssh. Other systems call it sshd.
    service=sshd
    ! systemctl cat ssh.service >/dev/null 2>&1 || service=ssh
    debug "SSH service: $service."
    service_state "$service.service" before
    # Does nothing when systemd starts SSH on demand; the next login reads the new settings.
    run systemctl try-reload-or-restart "$service.service"
    service_state "$service.service" after
    warn_session "Open a new SSH session to see the messages."
}

main "$@"
