#!/bin/sh
# Turns on UFW. It blocks incoming traffic, except SSH and the ports you open, on the chosen network interfaces.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/firewall.sh | sudo sh -s -- [--firewall-interface <interfaceName>] [--firewall-allow-ports <port>,<port>] [--firewall-forward-tailscale] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.7.3'
title='Firewall setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Turns on UFW. It blocks incoming traffic, except SSH and the ports you open, on the chosen network interfaces.'
usage='firewall.sh [--firewall-interface <interfaceName>] [--firewall-allow-ports <port>,<port>] [--firewall-forward-tailscale] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

# The name in the log lines and of the state file.
state_script='firewall'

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

install_packages() {
    if command -v apt-get >/dev/null 2>&1; then
        run env DEBIAN_FRONTEND=noninteractive apt-get update </dev/null
        run env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 install -y "$@" </dev/null
    elif command -v dnf >/dev/null 2>&1; then
        run dnf install -y "$@" </dev/null
    else
        run pacman -S --needed --noconfirm "$@" </dev/null
    fi
}

check_interfaces() {
    set -f
    [ -n "$1" ] || echo "Choose at least one network interface. The option is --firewall-interface <interfaceName>."
    for interface in $1; do
        if [ "$interface" = tailscale0 ] && [ "$has_tailscale" -eq 1 ]; then continue; fi
        ip link show dev "$interface" >/dev/null 2>&1 && continue
        printf "Network interface '%s' does not exist. List them with: ip -br link\n" "$interface"
        return 0
    done
}

check_more_ports() {
    [ -z "$1" ] || check_ports "$1"
}

# Reads the output of "ufw show added". Prints the interfaces where this script opened SSH or an extra port, and those where a
# rule without our mark allows $ssh_ports from everywhere. A rule for some addresses only does not count, as a tick opens SSH for all.
open_interfaces() {
    awk -v mark="$ufw_mark" -v ssh_ports="$(printf '%s\n' "$ssh_ports" | paste -sd ' ' -)" '
        !/^ufw (allow|limit) in on / { next }
        {
            note = ""
            at = index($0, " comment \047")
            if (at) { note = substr($0, at + 10); $0 = substr($0, 1, at - 1) }
            if (index(note, mark "SSH over ") == 1) { print $5; next }
            if (index(note, mark "Extra port ") == 1) { extra = 1; print $5; next }
            sub(/ log(-all)? to /, " to ")
            if ($6 " " $7 == "to any" && $8 " " $9 == "app OpenSSH") { $8 = "port"; $9 = 22 }
            if ($6 " " $7 " " $8 != "to any port" || ($10 == "proto" && $11 != "tcp")) next
            # The port can be a list with ranges, such as 22,8000:8010.
            count = split($9, parts, ",")
            wanted = split(ssh_ports, ports, " ")
            for (i = 1; i <= count; i++) {
                ends = split(parts[i], range, ":")
                for (j = 1; j <= wanted; j++)
                    if (ports[j] + 0 >= range[1] + 0 && ports[j] + 0 <= range[ends] + 0) by_hand[++hands] = $5
            }
        }
        # Extra ports open on every ticked interface. So with some open, one that only has your own SSH rule stays unticked.
        # That rule stays as it is, so SSH stays open there.
        END { if (!extra) for (i = 1; i <= hands; i++) print by_hand[i] }
    '
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    interfaces=
    open_ports=
    forward=
    while [ $# -gt 0 ]; do
        case $1 in
            --firewall-interface) [ $# -ge 2 ] || fail "--firewall-interface needs a value."; interfaces="$interfaces ${2%%@*}"; shift 2 ;;
            --firewall-allow-ports) [ $# -ge 2 ] || fail "--firewall-allow-ports needs a value."; open_ports=$2; shift 2 ;;
            --firewall-forward-tailscale) forward=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    if [ "$machine_ok" -eq 1 ]; then
        machine_sshd
        machine_check "is firewalld off"
        if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --quiet --state 2>/dev/null; then
            machine_failed "firewalld is already running. Two firewalls clash. To use UFW instead, run: sudo systemctl disable --now firewalld"
        else
            machine_passed "firewalld is not running."
        fi
        machine_installs ufw UFW
    fi
    machine_end

    show_read ip route show default
    default_interface=$(ip route show default | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }')
    default_interface=${default_interface%%@*}
    has_tailscale=0
    # An installed Tailscale counts too. Its interface can come later, and a UFW rule for one that is not there yet is fine.
    if command -v tailscale >/dev/null 2>&1 || ip link show dev tailscale0 >/dev/null 2>&1; then has_tailscale=1; fi
    debug "Default interface: ${default_interface:-$none_text}. Tailscale found: $has_tailscale."

    check_given check_interfaces "${interfaces# }"
    check_given check_ports "$open_ports"
    if [ "$forward" = 1 ]; then
        [ "$has_tailscale" -eq 1 ] || fail "--firewall-forward-tailscale needs Tailscale. Run tailscale.sh first."
        [ -n "$default_interface" ] || fail "--firewall-forward-tailscale needs a default route."
    fi

    # Read the ports from SSH itself, so the running SSH port is always allowed.
    run mkdir -p /run/sshd
    show_read sshd -T
    ssh_ports=$(sshd -T | awk 'tolower($1) == "port" { print $2 }' | sort -u)
    [ -n "$ssh_ports" ] || fail "Could not read the SSH port. The firewall was not changed."
    debug "SSH ports: $(printf "%s\n" "$ssh_ports" | paste -sd, -)."

    if [ -z "$interfaces" ]; then
        suggested=$default_interface
        entries=$(interface_rows)
        if [ "$has_tailscale" -eq 1 ]; then
            # Never Tailscale alone, as that would close SSH on the main network without a question.
            [ -z "$default_interface" ] || suggested="$suggested tailscale0"
            printf '%s\n' "$entries" | grep -q '^tailscale0[[:space:]]' || entries="$entries
$(printf 'tailscale0\tNot connected\t-')"
        fi
        # The ones that are open now stay ticked, so a rerun closes SSH nowhere by itself. One that is gone is left out.
        earlier=
        if command -v ufw >/dev/null 2>&1; then
            show_read ufw show added
            for interface in $(ufw show added | open_interfaces); do
                case "$earlier " in *" $interface "*) continue ;; esac
                if [ -z "$(check_interfaces "$interface")" ]; then
                    earlier="$earlier $interface"
                else
                    debug "A rule opens '$interface', but this system has no such interface now. It is left out."
                fi
            done
            debug "Interfaces that UFW rules open for SSH or extra ports now: $(quoted "${earlier# }")."
        else
            debug "UFW is not installed yet, so it has no rules."
        fi
        # In the question only those are ticked, so Enter also opens nothing new. --defaults adds the usual ones.
        if [ -n "$earlier" ] && can_ask; then
            suggested=$earlier
            debug "Only the interfaces that are open now start ticked."
        else
            debug "Suggested: the default interface, Tailscale if it is there, and the ones that are open now."
            suggested="$suggested$earlier"
        fi
        # SSH needs at least one, so with a single interface there is no choice.
        interfaces=$(only_one "$(printf '%s\n' "$entries" | cut -f 1)")
        if [ -n "$interfaces" ]; then
            check check_interfaces "$interfaces"
            log "SSH is allowed on '$interfaces', the only network interface."
        else
            table_rows 'Interface|State|Addresses' "$entries"
            tick "Network interfaces to allow SSH on" "$suggested" "$table_body" check_interfaces "$table_head"
            interfaces=$answer
        fi
    else
        from_flag "Network interfaces to allow SSH on" --firewall-interface "${interfaces# }"
    fi
    # What an earlier run opened is the default of the questions, so Enter closes nothing by surprise.
    rules_now=
    if can_ask && command -v ufw >/dev/null 2>&1; then
        show_read ufw show added
        rules_now=$(ufw show added)
        debug "UFW rules now: '$(printf '%s\n' "$rules_now" | grep -c '^ufw ')'."
    fi
    if [ -z "$open_ports" ]; then
        open_now=$(printf '%s\n' "$rules_now" | sed -n "s/.* comment '${ufw_mark}Extra port \([^ ]*\) over .*/\1/p" | sed 's#/tcp$##' | awk '!seen[$0]++' | paste -sd , -)
        ask_kept "Ports to open next to SSH, separated by commas, such as 80,443 or 51820/udp" "$open_now" check_more_ports
        open_ports=$answer
    else
        from_flag "Ports to open next to SSH" --firewall-allow-ports "$open_ports"
    fi
    if [ -z "$forward" ]; then
        forward=0
        # Tailscale traffic can only be passed on when there is a main network.
        if [ "$has_tailscale" -eq 1 ] && [ -n "$default_interface" ]; then
            forward_now=n
            case $rules_now in *" comment '${ufw_mark}Forward Tailscale to "*) forward_now=y ;; esac
            [ "$forward_now" = n ] || debug "An earlier run let Tailscale devices reach the main network, so yes is the default."
            ask_yes "Let your Tailscale devices reach the main network through this device? Shared networks and an exit node need it" "$forward_now"
            forward=$answer
        else
            debug "Not asked about Tailscale devices and the main network, as that needs both Tailscale and a default route."
        fi
    else
        from_flag "Let Tailscale devices reach the main network" --firewall-forward-tailscale yes
    fi
    debug "Interfaces: ${interfaces# }. Open ports: ${open_ports:-$none_text}. Forward Tailscale: $forward."

    if ! command -v ufw >/dev/null 2>&1; then
        log "Installing UFW."
        enable_epel
        install_packages ufw
    fi

    # New rules go in before old ones go out, so SSH stays open the whole time.
    ssh_kept=
    for interface in $interfaces; do
        for port in $ssh_ports; do
            log "Allowing SSH on '$interface', port '$port'."
            add_rule "allow in on $interface to any port $port proto tcp" "SSH over $interface on port $port"
            ssh_kept="$ssh_kept
SSH over $interface on port $port"
        done
    done
    port_kept=
    open_already=$(printf '%s\n' "$open_ports" | tr , '\n' | grep -xF "$ssh_ports") || :
    [ -z "$open_already" ] || debug "Extra port $(quoted "$open_already") gets no rule of its own, as SSH uses it."
    # Each port once. A TCP port that SSH uses is open already.
    for open_port in $(printf '%s\n' "$open_ports" | tr , '\n' | awk '!seen[$0]++' | grep -vxF "$ssh_ports"); do
        port=${open_port%/udp}
        proto=tcp
        [ "$port" = "$open_port" ] || proto=udp
        for interface in $interfaces; do
            log "Opening port '$port/$proto' on '$interface'."
            add_rule "allow in on $interface to any port $port proto $proto" "Extra port $port/$proto over $interface"
            port_kept="$port_kept
Extra port $port/$proto over $interface"
        done
    done
    forward_kept=
    if [ "$forward" -eq 1 ]; then
        log "Allowing traffic from Tailscale to '$default_interface'."
        add_rule "route allow in on tailscale0 out on $default_interface" "Forward Tailscale to $default_interface"
        forward_kept="Forward Tailscale to $default_interface"
    fi
    remove_old_rules 'SSH over ' "$ssh_kept"
    remove_old_rules 'Extra port ' "$port_kept"
    remove_old_rules 'Forward Tailscale to ' "$forward_kept"

    service_state ufw before
    run ufw default deny incoming
    run ufw default allow outgoing
    run ufw --force enable
    run systemctl enable --quiet ufw.service
    service_state ufw after
    show_read ufw status verbose
    ufw status verbose
    warn_alone "Keep this session open and test SSH from a new terminal."
}

main "$@"
