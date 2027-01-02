#!/bin/sh
# Installs Tailscale, signs in and turns on automatic updates. It can also share networks or act as an exit node.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/tailscale.sh | sudo sh -s -- [--tailscale-routes <networkRange>,<networkRange>] [--tailscale-exit-node] [--tailscale-accept-routes] [--tailscale-sign-in-later] [--uninstall] [--delete-data] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.10.1'
title='Tailscale setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs Tailscale, signs in and turns on automatic updates. It can also share networks or act as an exit node.'
usage='tailscale.sh [--tailscale-routes <networkRange>,<networkRange>] [--tailscale-exit-node] [--tailscale-accept-routes] [--tailscale-sign-in-later] [--uninstall] [--delete-data] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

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
        debug "Setting '$1' waits for the sign-in."
    else
        run tailscale set "$1"
        success "$2"
    fi
}

# Prints the ports of SSH. sshd needs its folder for that, and with a start on demand it is missing until the first login.
ssh_ports_now() {
    mkdir -p /run/sshd
    sshd -T 2>/dev/null | awk 'tolower($1) == "port" { print $2 }'
}

# Succeeds when UFW is on and no rule lets SSH in over tailscale0. As in UFW, a rule that closes SSH everywhere ends the search.
ssh_is_closed() {
    show_read ufw status
    case $(LC_ALL=C ufw status 2>/dev/null) in
        *'Status: active'*) ;;
        *) debug "UFW is not on, so it does not stop SSH over Tailscale."; return 1 ;;
    esac
    ssh_ports=$(ssh_ports_now)
    show_read ufw show added
    # The ports are numbers, one on each line, so splitting them is safe.
    # shellcheck disable=SC2086
    ssh_rule=$(LC_ALL=C ufw show added | ufw_rows $ssh_ports | awk -F '\t' '
        $4 == "closed" { exit }
        $1 == "allow in on tailscale0" || ($3 == "tailscale0" && $4 != "-") || ($3 == "-" && $4 == "all") { print $2; exit }')
    debug "UFW is on. Rule that lets SSH in over Tailscale: $(quoted "$ssh_rule")."
    [ -z "$ssh_rule" ]
}

# Succeeds when UFW is on and lets SSH in over Tailscale at most: over tailscale0, or from the addresses of Tailscale. Tailscale can let it
# in even without a rule, as its own rules come before those of UFW. Without it, nobody could log in over SSH then.
ssh_only_over_tailscale() {
    show_read ufw status
    case $(LC_ALL=C ufw status 2>/dev/null) in *'Status: active'*) ;; *) return 1 ;; esac
    command -v sshd >/dev/null 2>&1 || return 1
    ssh_ports=$(ssh_ports_now)
    [ -n "$ssh_ports" ] || fail "Could not read the SSH port, so it is not sure that you can still log in without Tailscale. Nothing was removed."
    show_read ufw show added
    # The ports are numbers, one on each line, so splitting them is safe.
    # shellcheck disable=SC2086
    LC_ALL=C ufw show added | ufw_rows $ssh_ports | awk -F '\t' '
        $4 == "closed" { exit }
        $3 == "tailscale0" || $2 ~ / from (100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.|fd7a:115c:a1e0:)/ { next }
        $4 != "-" { elsewhere = 1 }
        END { exit elsewhere }'
}

# Removes Tailscale, its package source and our forwarding file. When the sign-in stays, a later install is the same device again.
uninstall() {
    ! ssh_only_over_tailscale ||
        fail "The firewall lets SSH in over Tailscale only, or not at all, so you could not log in anymore. Run firewall.sh first and allow SSH on another interface. Nothing was removed."
    if [ -n "$delete_data" ]; then
        from_flag "Keep the sign-in of Tailscale" --delete-data no
    elif [ -n "${FEBKOSQ8_SETUP_STEPS:-}" ]; then
        # setup-machine.sh has asked it already, and gives the option after a no.
        delete_data=0
    else
        ask_delete_data tailscale "$HOME"
    fi
    stop_service tailscaled.service
    remove_packages tailscale tailscale-archive-keyring
    check_gone tailscale Tailscale
    run rm -f /etc/apt/sources.list.d/tailscale.list /usr/share/keyrings/tailscale-archive-keyring.gpg /etc/yum.repos.d/tailscale.repo
    if is_managed /etc/sysctl.d/99-tailscale.conf; then
        run rm -f /etc/sysctl.d/99-tailscale.conf
        log "Network forwarding stays on until the next restart, as another program such as Docker can need it."
    fi
    if [ "$delete_data" -eq 1 ]; then
        delete_data_folder /var/lib/tailscale
    elif [ -d /var/lib/tailscale ]; then
        log "The sign-in is still in '/var/lib/tailscale'. A new Tailscale finds it there."
    fi
    warn "This device is still in your Tailscale account. To remove it there too, open: https://login.tailscale.com/admin/machines"
}

# Asks for all that no option gave, with $rows. The networks go into $networks.
questions() {
    answer=
    if [ -n "$rows" ]; then
        table_rows 'Option|What it does' "$(printf '%s\n' "$rows" | cut -f 2-)"
        tick "What else should Tailscale do on this device?" "$routes_now $exit_now $accept_now" "$table_body" check_anything "$table_head" \
            "$(printf '%s\n' "$rows" | cut -f 1)"
    fi
    networks='' other_network=''
    for row in $answer; do
        case $row in
            other) other_network=1 ;;
            exit-node) exit_node=1 ;;
            use-shared) accept_routes=1 ;;
            *) networks="$networks${networks:+,}$row" ;;
        esac
    done
    [ -n "$other_network" ] || return 0
    ask "Other networks to share, separated by commas, such as 192.168.1.0/24. Leave empty for none" '' check_routes
    networks=$(printf '%s\n' "$networks,$answer" | tr , '\n' | awk 'NF && !seen[$0]++' | paste -sd , -)
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    uninstall=0
    delete_data=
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

    machine_start
    machine_root
    [ "$uninstall" -eq 0 ] || { machine_end; uninstall; return 0; }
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
    # What is on already starts ticked. Without a question these stay empty, so nothing is turned off then.
    routes_now='' exit_now='' accept_now=''
    if can_ask && command -v tailscale >/dev/null 2>&1; then
        show_read tailscale debug prefs
        prefs=$(tailscale debug prefs 2>/dev/null | tr -d ' \t\n') || prefs=
        [ -n "$prefs" ] || debug "Tailscale showed no settings, so nothing counts as set already."
        routes_now=$(printf '%s\n' "$prefs" | sed -n 's/.*"AdvertiseRoutes":\[\([^]]*\)\].*/\1/p' | tr -d '"' | tr , '\n')
        # An exit node shares these two.
        ! printf '%s\n' "$routes_now" | grep -Fxq 0.0.0.0/0 || exit_now=exit-node
        routes_now=$(printf '%s\n' "$routes_now" | grep -vx -e '0\.0\.0\.0/0' -e '::/0' | paste -sd ' ' -)
        case $prefs in *'"RouteAll":true'*) accept_now=use-shared ;; esac
        debug "On now: networks $(quoted "$routes_now"), exit node $(quoted "$exit_now"), networks of other devices $(quoted "$accept_now")."
    elif can_ask; then
        debug "Tailscale is not installed yet, so it has no settings that could be the defaults."
    else
        debug "This run asks nothing, so the Tailscale settings of now were not read. What is on stays on."
    fi
    networks=
    if [ -n "$routes" ]; then
        from_flag "Networks to share" --tailscale-routes "$routes"
    elif can_ask; then
        # The ones this device is on, without those of Docker and of Tailscale itself, and then the other ones that it shares now.
        networks=$(ip -4 route show scope link 2>/dev/null | awk '$1 ~ "/" && !/ dev (docker|br-|veth|tailscale)/ { print $1 }')
        [ -n "$networks" ] || debug "Found no network that this device is on, next to the ones of Docker and Tailscale."
        networks=$(printf '%s\n' "$networks" "$routes_now" | tr ' ' '\n' | awk 'NF && !seen[$0]++')
    fi
    [ -z "$exit_node" ] || from_flag "Exit node" --tailscale-exit-node yes
    [ -z "$accept_routes" ] || from_flag "Use shared networks" --tailscale-accept-routes yes
    # The name of each row, and then its cells, with the flag of "tailscale set" for it. The last cell has at most 22 characters, so that
    # the table fits in 80 columns with every IPv4 network.
    rows=$(
        [ -n "$routes" ] || {
            printf '%s\n' "$networks" | awk 'NF { print $1 "\tShare \047" $1 "\047 (--advertise-routes)\tOther devices reach it" }'
            printf 'other\tShare another network (--advertise-routes)\tYou type it next\n'
        }
        [ -n "$exit_node" ] || printf 'exit-node\tExit node (--advertise-exit-node)\tOthers go online here\n'
        [ -n "$accept_routes" ] || printf 'use-shared\tUse shared networks (--accept-routes)\tUse what others share\n'
    )
    back_run questions 'exit_node accept_routes'
    routes=${routes:-$networks} exit_node=${exit_node:-0} accept_routes=${accept_routes:-0}
    debug "Routes: ${routes:-$none_text}. Exit node: $exit_node. Accept routes: $accept_routes."

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0

    if command -v tailscale >/dev/null 2>&1; then
        log "Tailscale is already installed."
    else
        log "Installing Tailscale."
        run curl -fsSL https://tailscale.com/install.sh -o "$work_dir/install.sh" || fail "Could not download the Tailscale installer."
        run sh "$work_dir/install.sh" </dev/null
    fi
    service_state tailscaled before
    run systemctl enable --now tailscaled
    service_state tailscaled after

    # Both are on after a new sign-in. On a device that is signed in already, one that was turned off stays off.
    set_dns=1
    set_updates=1
    show_read tailscale status
    if tailscale status >/dev/null 2>&1; then
        log "This device is already signed in."
        later=0
        show_read tailscale debug prefs
        prefs=$(tailscale debug prefs 2>/dev/null | tr -d ' \t\n') || prefs=
        case $prefs in
            '') set_dns=0 set_updates=0; log "The Tailscale settings cannot be read, so Tailscale DNS and automatic updates stay as they are." ;;
            *'"CorpDNS":false'*) set_dns=0; log "Tailscale DNS is turned off on this device. It stays off." ;;
        esac
        # It has no value while nobody chose one.
        case $prefs in
            *'"AutoUpdate":{'*'"Apply":false'*) set_updates=0; log "Automatic updates of Tailscale are turned off on this device. They stay off." ;;
        esac
    elif [ "$later" -eq 0 ]; then
        warn "Open the link below to sign in."
        run tailscale up
    else
        debug "This device is not signed in. It stays so for now, because of --tailscale-sign-in-later."
    fi

    # The first "tailscale up" puts every setting back to its default, so settings from before the sign-in would be lost.
    if [ "$later" -eq 0 ]; then
        [ "$set_dns" -eq 0 ] || run tailscale set --accept-dns=true
        [ "$set_updates" -eq 0 ] || run tailscale set --auto-update=true || warn "Automatic updates are not available here. Continuing."
    fi
    [ "$accept_routes" -eq 0 ] || apply --accept-routes=true "This device uses networks shared by other devices."
    # What was on and lost its tick goes off. The networks and the exit node that stay are set again below, so neither can take the other along.
    [ "$accept_routes" -eq 1 ] || [ -z "$accept_now" ] || apply --accept-routes=false "This device does not use shared networks anymore."
    [ -n "$routes" ] || [ -z "$routes_now" ] || apply --advertise-routes= "This device shares no networks anymore."
    [ "$exit_node" -eq 1 ] || [ -z "$exit_now" ] || apply --advertise-exit-node=false "This device is not an exit node anymore."

    if [ -n "$routes" ] || [ "$exit_node" -eq 1 ]; then
        debug "Forwarding before this: IPv4 $(quoted "$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null)"), IPv6 $(quoted "$(cat /proc/sys/net/ipv6/conf/all/forwarding 2>/dev/null)"). '1' is on."
        save_own /etc/sysctl.d/99-tailscale.conf
        show_write /etc/sysctl.d/99-tailscale.conf
        cat > /etc/sysctl.d/99-tailscale.conf <<EOF
$(fus_header 'network forwarding for Tailscale')
# Only a run with shared networks or an exit node replaces this file.
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
EOF
        run sysctl -p /etc/sysctl.d/99-tailscale.conf
        [ -z "$routes" ] || apply "--advertise-routes=$routes" "Shared networks: $routes"
        [ "$exit_node" -eq 0 ] || apply --advertise-exit-node=true "This device is offered as an exit node."
        warn_alone "Approve this in the Tailscale admin console${later_settings:+ after you sign in}: https://login.tailscale.com/admin/machines"
    else
        debug "No shared networks and no exit node, so forwarding is not changed."
    fi
    if [ "$later" -eq 1 ]; then
        # Automatic updates go last, as they are not available everywhere. The to-do list of proxmox-container.sh has this too.
        warn_alone "This device is not signed in to Tailscale yet. To do that later, run on this device: sudo sh -c 'tailscale up && tailscale set --accept-dns=true$later_settings && tailscale set --auto-update=true'"
    else
        case " ${FEBKOSQ8_SETUP_STEPS:-} " in
            *' firewall '*) debug "The step 'firewall' comes later in this run, so nothing is said about SSH over Tailscale." ;;
            *) ! ssh_is_closed || warn "Run firewall.sh next, so SSH also works over Tailscale." ;;
        esac
    fi
}

main "$@"
