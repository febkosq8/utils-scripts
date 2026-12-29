#!/bin/sh
# Installs Docker, starts it, and can let a user run it without sudo.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/docker.sh | sudo sh -s -- [--user <userName>] [--uninstall] [--delete-data] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.7.0'
title='Docker setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs Docker, starts it, and can let a user run it without sudo.'
usage='docker.sh [--user <userName>] [--uninstall] [--delete-data] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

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

# Asks who may run Docker without sudo. New users go into $user, and those who lose it into $users_out. The answers are never saved.
questions() {
    if [ -n "$user" ]; then
        from_flag "User who may run Docker without sudo" --user "$user"
        return 0
    fi
    users=$(login_users)
    if [ -z "$users" ]; then
        log "There is no user to give Docker without sudo."
        return 0
    fi
    # Only of the users in the list. Others, such as root, stay in the group.
    members=$(getent group docker | cut -d: -f4 | tr , '\n' | grep -xF -e "$users" | paste -sd ' ' -) || :
    table_rows 'User|ID|Home' "$(printf '%s\n' "$users" | user_rows)"
    tick "Users who may run Docker without sudo. This gives them root power" "$members" "$table_body" check_anything "$table_head"
    [ -z "$back" ] || return 0
    ticked=$answer
    for name in $ticked; do
        case " $members " in *" $name "*) ;; *) user="$user${user:+ }$name" ;; esac
    done
    for name in $members; do
        case " $ticked " in *" $name "*) continue ;; esac
        ask_yes "User '$name' can run Docker without sudo now. Take that away?" n
        [ -z "$back" ] || return 0
        [ "$answer" -eq 0 ] || users_out="$users_out${users_out:+ }$name"
    done
}

# Deletes the images, containers and volumes.
delete_docker_data() {
    delete_data_folder /var/lib/docker
    if [ -e /var/lib/containerd ] && command -v containerd >/dev/null 2>&1; then
        warn "'/var/lib/containerd' stays, as containerd is still installed. It can have images of Docker."
    else
        delete_data_folder /var/lib/containerd
    fi
}

# Removes Docker, from its own installer or from the system. Its data goes only when the user said so.
uninstall() {
    stop_service docker.socket
    stop_service docker.service
    set -- docker-ce docker-ce-cli docker-ce-rootless-extras docker-buildx-plugin docker-compose-plugin docker-model-plugin \
        docker.io docker-cli docker-buildx docker-compose docker-compose-v2 moby-engine
    # Kubernetes can run its containers with the containerd of Docker.
    command -v kubelet >/dev/null 2>&1 || set -- "$@" containerd.io
    # On Debian, the package with this name is another program.
    ! command -v pacman >/dev/null 2>&1 || set -- "$@" docker
    remove_packages "$@"
    check_gone docker Docker
    run rm -f /etc/apt/sources.list.d/docker.list /etc/apt/sources.list.d/docker.sources /etc/apt/keyrings/docker.asc /etc/yum.repos.d/docker-ce.repo
    if [ "$delete_data" -eq 1 ]; then
        delete_docker_data
    elif [ -d /var/lib/docker ]; then
        log "Your images, containers and volumes are still in '/var/lib/docker'. A new Docker finds them there."
    fi
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    uninstall=0
    delete_data=
    user=
    while [ $# -gt 0 ]; do
        case $1 in
            --user) [ $# -ge 2 ] || fail "--user needs a value."; user=$2; shift 2 ;;
            --uninstall) uninstall=1; shift ;;
            --delete-data) delete_data=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done
    [ -z "$delete_data" ] || [ "$uninstall" -eq 1 ] || fail "--delete-data needs --uninstall."

    # Docker's own installer decides which systems it supports, so that is not checked here.
    machine_start
    machine_root
    machine_end
    if [ "$uninstall" -eq 1 ]; then
        if [ -n "$delete_data" ]; then
            from_flag "Keep the data of Docker" --delete-data no
        elif [ -n "${FEBKOSQ8_SETUP_STEPS:-}" ]; then
            # setup-machine.sh has asked it already, and gives the option after a no.
            delete_data=0
        else
            ask_delete_data docker "$HOME"
        fi
        uninstall
        return 0
    fi

    check_given check_user "$user"
    users_out=
    back_run questions 'user users_out'
    debug "New users for Docker without sudo: ${user:-$none_text}. Users who lose it: ${users_out:-$none_text}."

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

    for name in $user; do
        run usermod -aG docker "$name"
        warn "User '$name' can use Docker without sudo. This gives them the same power as root."
        warn_session "It works after '$name' logs in again."
    done
    for name in $users_out; do
        run gpasswd -d "$name" docker
        success "User '$name' cannot use Docker without sudo anymore."
        warn_session "Where '$name' is logged in now, it still works until they log out."
    done
    success "Installed: $(docker --version)"
}

main "$@"
