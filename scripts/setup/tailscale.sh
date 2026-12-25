#!/bin/sh
# Installs Tailscale, signs in and turns on automatic updates. It can also share networks or act as an exit node.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/tailscale.sh | sudo sh -s -- [--tailscale-routes <networkRange>,<networkRange>] [--tailscale-exit-node] [--tailscale-accept-routes] [--tailscale-sign-in-later] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.5.0'
title='Tailscale setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs Tailscale, signs in and turns on automatic updates. It can also share networks or act as an exit node.'
usage='tailscale.sh [--tailscale-routes <networkRange>,<networkRange>] [--tailscale-exit-node] [--tailscale-accept-routes] [--tailscale-sign-in-later] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

# The name in the log lines and of the state file.
state_script='tailscale'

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

check_routes() {
    [ -n "$1" ] || return 0
    # The extra comma keeps an empty last entry, so that it is refused too.
    ranges="$1,"
    set -f
    IFS=,
    for range in $ranges; do
        is_range "$range" && continue
        printf "Not a network range: '%s'. Use ranges such as 192.168.1.0/24, separated by commas.\n" "$range"
        return 0
    done
}

# Usage: apply SETTING TEXT. Changes a Tailscale setting and says so. Without a sign-in it goes into the command for later.
apply() {
    if [ "$later" -eq 1 ]; then
        later_settings="$later_settings $1"
    else
        tailscale set "$1"
        success "$2"
    fi
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    later=0
    later_settings=
    routes=
    exit_node=
    accept_routes=
    while [ $# -gt 0 ]; do
        case $1 in
            --tailscale-routes) [ $# -ge 2 ] || fail "--tailscale-routes needs a value."; routes=$2; shift 2 ;;
            --tailscale-exit-node) exit_node=1; shift ;;
            --tailscale-accept-routes) accept_routes=1; shift ;;
            --tailscale-sign-in-later) later=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    machine_check "can Tailscale make its network device"
    if ! systemd-detect-virt --container --quiet; then
        machine_passed "this is not a container, so it needs no /dev/net/tun from a host."
    elif [ -c /dev/net/tun ]; then
        machine_passed "this container has /dev/net/tun."
    else
        machine_failed "this container has no /dev/net/tun. In Proxmox, add it under Resources > Add > Device Passthrough, then restart the container."
    fi
    machine_end

    check_given check_routes "$routes"
    if [ -z "$routes" ]; then
        if can_ask; then
            # Without the networks of Docker and of Tailscale itself.
            near=$(ip -4 route show scope link 2>/dev/null | awk '$1 ~ "/" && !/ dev (docker|br-|veth|tailscale)/ && !seen[$1]++ { print $1 }' | paste -sd , -)
            [ -z "$near" ] || log "Networks this device is on: $near"
        fi
        ask "Networks to share, separated by commas. Leave empty for none" '' check_routes
        routes=$answer
    fi
    [ -n "$exit_node" ] || { ask_yes "Offer this device as an exit node?" n; exit_node=$answer; }
    [ -n "$accept_routes" ] || { ask_yes "Use networks shared by your other devices?" n; accept_routes=$answer; }
    debug "Routes: ${routes:-none}. Exit node: $exit_node. Accept routes: $accept_routes."

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0

    if command -v tailscale >/dev/null 2>&1; then
        log "Tailscale is already installed."
    else
        log "Installing Tailscale."
        curl -fsSL https://tailscale.com/install.sh -o "$work_dir/install.sh" || fail "Could not download the Tailscale installer."
        sh "$work_dir/install.sh" </dev/null
    fi
    systemctl enable --now tailscaled

    if tailscale status >/dev/null 2>&1; then
        log "This device is already signed in."
        later=0
    elif [ "$later" -eq 0 ]; then
        warn "Open the link below to sign in."
        tailscale up
    fi

    # The first "tailscale up" puts every setting back to its default, so settings from before the sign-in would be lost.
    if [ "$later" -eq 0 ]; then
        tailscale set --accept-dns=true
        tailscale set --auto-update=true || warn "Automatic updates are not available here. Continuing."
    fi
    [ "$accept_routes" -eq 0 ] || apply --accept-routes=true "This device uses networks shared by other devices."

    if [ -n "$routes" ] || [ "$exit_node" -eq 1 ]; then
        printf 'net.ipv4.ip_forward = 1\nnet.ipv6.conf.all.forwarding = 1\n' > /etc/sysctl.d/99-tailscale.conf
        debug "Wrote /etc/sysctl.d/99-tailscale.conf."
        sysctl -p /etc/sysctl.d/99-tailscale.conf
        [ -z "$routes" ] || apply "--advertise-routes=$routes" "Shared networks: $routes"
        [ "$exit_node" -eq 0 ] || apply --advertise-exit-node=true "This device is offered as an exit node."
        warn "Approve this in the Tailscale admin console${later_settings:+ after you sign in}: https://login.tailscale.com/admin/machines"
    fi
    if [ "$later" -eq 1 ]; then
        # Automatic updates go last, as they are not available everywhere.
        warn "This device is not signed in to Tailscale yet. To do that later, run on this device: sudo sh -c 'tailscale up && tailscale set --accept-dns=true$later_settings && tailscale set --auto-update=true'"
    else
        warn "Run firewall.sh next, so SSH also works over Tailscale."
    fi
}

main "$@"
