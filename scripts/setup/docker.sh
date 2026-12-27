#!/bin/sh
# Installs Docker, starts it, and can let a user run it without sudo.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/docker.sh | sudo sh -s -- [--user <userName>] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.6.5'
title='Docker setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs Docker, starts it, and can let a user run it without sudo.'
usage='docker.sh [--user <userName>] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

# The name in the log lines and of the state file.
state_script='docker'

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

check_user() {
    id "$1" >/dev/null 2>&1 || printf "User '%s' does not exist.\n" "$1"
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    user=
    while [ $# -gt 0 ]; do
        case $1 in
            --user) [ $# -ge 2 ] || fail "--user needs a value."; user=$2; shift 2 ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    # Docker's own installer decides which systems it supports, so that is not checked here.
    machine_start
    machine_root
    machine_end

    check_given check_user "$user"
    if [ -z "$user" ]; then
        # This script takes it from no one, so only the users who do not have it yet are listed.
        members=$(getent group docker | cut -d: -f4)
        not_members=$(login_users | grep -vxF -e "$(printf '%s\n' "$members" | tr , '\n')") || :
        if [ -z "$not_members" ]; then
            log "There is no other user to give Docker without sudo. Users who have it already: ${members:-$none_text}"
        else
            if [ -n "$members" ] && can_ask; then log "Users who can run Docker without sudo already: $members"; else debug "Members of the group 'docker' now: $(quoted "$members")."; fi
            table_rows 'User|ID|Home' "$(printf '%s\t' - -; echo -; printf '%s\n' "$not_members" | user_rows)"
            choose "User who may run Docker without sudo. This gives them root power" none "$(row_values)" "$table_head"
            [ "$answer" = none ] || user=$answer
        fi
    else
        from_flag "User who may run Docker without sudo" --user "$user"
    fi
    debug "User for Docker: ${user:-$none_text}."

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0

    # Docker's own installer does not support Arch or Kali, so those use their own packages.
    if command -v docker >/dev/null 2>&1; then
        log "Docker is already installed."
        debug "Path of Docker: '$(command -v docker)'. It is not updated here."
    elif command -v pacman >/dev/null 2>&1; then
        debug "Package manager: pacman."
        run pacman -S --needed --noconfirm docker docker-buildx docker-compose </dev/null
    elif grep -Eq '^ID="?kali"?$' /etc/os-release; then
        debug "OS: Kali. Using its own docker.io package."
        install_packages docker.io docker-compose
    else
        debug "Using the installer from get.docker.com."
        run curl -fsSL https://get.docker.com -o "$work_dir/get-docker.sh" || fail "Could not download the Docker installer."
        # shortcut: the installer does not wait for the lock of apt itself, so this waits right before it. If a lock still stops it
        # often, run the installer again too.
        update_packages
        run sh "$work_dir/get-docker.sh" </dev/null
    fi
    service_state docker before
    run systemctl enable --now docker
    service_state docker after

    if [ -n "$user" ]; then
        run usermod -aG docker "$user"
        warn "User '$user' can use Docker without sudo. This gives them the same power as root."
        warn_session "It works after '$user' logs in again."
    fi
    success "Installed: $(docker --version)"
}

main "$@"
