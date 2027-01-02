#!/bin/sh
# Hides the welcome text of the system at login, and the package news of Ubuntu.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/quiet-messages.sh | sudo sh -s -- [--uninstall] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.6.1'
title='Quiet login messages setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Hides the welcome text of the system at login, and the package news of Ubuntu.'
usage='quiet-messages.sh [--uninstall] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

# The name in the log lines and of the state file.
state_script='quiet-messages'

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

# Shows the welcome text and the package news again. Only a line with our mark in front was turned off by this script. Before version 1.6.1
# it left just a # there, as people do by hand, so such a line stays off.
uninstall() {
    turned_on=0
    for pam_file in /etc/pam.d/sshd /etc/pam.d/system-login; do
        ! grep -Eqs '^#-?session[[:space:]].*pam_motd\.so' "$pam_file" ||
            warn "'$pam_file' has a welcome text that was turned off by hand or by an earlier version. It stays off. To turn it on, remove the # in front of 'session' there."
        if ! grep -qs "^# $fus_mark.*pam_motd\.so" "$pam_file"; then
            debug "'$pam_file' has no welcome text that this script turned off."
            continue
        fi
        run sed -i "/^# $fus_mark.*pam_motd\.so/s/^# $fus_mark//" "$pam_file"
        turned_on=1
        success "Welcome text turned on again in '$pam_file'."
    done
    [ "$turned_on" -eq 1 ] || log "This script has turned no welcome text off here."
    if command -v pro >/dev/null 2>&1; then
        run pro config set apt_news=true
        success "Apt news turned on again, as Ubuntu has it by default."
    fi
}

main() {
    load_shared common.sh
    state_start "$@"
    uninstall=0
    while [ $# -gt 0 ]; do
        case $1 in
            --uninstall) uninstall=1; shift ;;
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

    # Most systems show the text from the sshd file. Arch does it from system-login, which logins at the machine itself use too.
    turned_off=0
    for pam_file in /etc/pam.d/sshd /etc/pam.d/system-login; do
        if ! grep -Eqs '^[^#].*pam_motd\.so' "$pam_file"; then
            if [ -f "$pam_file" ]; then debug "'$pam_file' has no line that shows the welcome text."; else debug "There is no '$pam_file' on this system."; fi
            continue
        fi
        run sed -i "/^[^#].*pam_motd\.so/s/^/# $fus_mark/" "$pam_file"
        turned_off=1
        success "Welcome text turned off in '$pam_file'."
    done
    if [ "$turned_off" -eq 1 ]; then
        :
    elif [ -f /etc/pam.d/sshd ]; then
        log "Welcome text is already off."
    else
        warn "OpenSSH server is not installed. Skipping the welcome text."
    fi

    if command -v pro >/dev/null 2>&1; then
        run pro config set apt_news=false
        success "Apt news turned off."
    else
        debug "The command 'pro', which shows the news of Ubuntu, was not found."
        log "This system has no package news to turn off."
    fi
}

main "$@"
