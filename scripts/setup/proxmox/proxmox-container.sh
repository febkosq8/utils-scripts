#!/bin/sh
# Runs on the Proxmox host, as root. Makes a new Linux container there and sets it up, or updates an existing one.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/proxmox-container.sh | sh -s -- --user <userName> [options] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# Inside a container, VM or other machine, use setup-machine.sh instead. Every option is listed in the README next to this script.
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.28.0'
title='Proxmox container setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Runs on the Proxmox host, as root. Makes a new Linux container there and sets it up, or updates an existing one.'
usage='proxmox-container.sh --user <userName> [--id <containerId>] [--hostname <hostName>] [--system <systemName>]
  [--template-storage <templateStorageName>] [--storage <diskStorageName>]
  [--disk <sizeInGb>] [--cores <coreCount>] [--memory <sizeInMb>] [--swap <sizeInMb>]
  [--bridge <bridgeName>] [--vlan <vlanTag>] [--mac-address <macAddress>]
  [--ip dhcp|<address>[/<bits>]] [--gateway <gatewayAddress>]
  [--dns <dnsAddress>] [--privileged] [--start-on-boot|--no-start-on-boot]
  [--github-user <githubNameOrUrl>] [--add-file-public-ssh-keys <pathToPublicKeys>] [--add-github-user-public-ssh-keys]
  [--add-url-public-ssh-keys <urlToPublicKeys>] [--add-febkosq8-public-ssh-keys]
  [--add-private-ssh-key <pathToPrivateKey>] [--passwordless-sudo|--no-passwordless-sudo] [--timezone <area>/<city>] [--ssh-port <sshPort>]
  [--ssh-allow-root-login] [--ssh-allow-password-login] [--ssh-max-login-tries <tryCount>]
  [--ssh-block-forwarding|--ssh-allow-x11-forwarding] [--skip <stepName>]
  [--firewall-allow-ports <port>,<port>] [--firewall-interface <interfaceName>] [--firewall-forward-tailscale]
  [--fail2ban-ban-after-failed-logins <failedLoginCount>] [--fail2ban-ban-duration <banDuration>] [--fail2ban-never-ban <addressOrRange>]
  [--no-fail2ban-never-ban-host] [--fail2ban-never-ban-tailscale]
  [--auto-updates-reboot-at <hour>:<minute>|--auto-updates-reboot-after <minuteCount>|--auto-updates-no-reboot]
  [--tailscale] [--tailscale-routes <networkRange>,<networkRange>] [--tailscale-exit-node] [--tailscale-accept-routes]
  [--docker] [--docker-without-sudo|--no-docker-without-sudo] [--node] [--node-version <nodeVersion>] [--pnpm|--no-pnpm] [--pm2]
  [--cloudflared] [--vscode-tunnel] [--zsh|--no-zsh]
  [--git|--no-git] [--git-name <gitName>] [--git-email <gitEmail>] [--git-add-private-gpg-key <pathToPrivateGpgKey>]
  [--git-use-github-ssh|--no-git-use-github-ssh] [--no-system-update]
  [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]
proxmox-container.sh --id <containerId> --setup-again [--user <userName>] [--no-system-update] [--defaults] [--verbose]
  [--state-dir <pathToStateFolder>] [--no-state-file]
  --setup-again sets up a container that is already there again, with setup-machine.sh inside it, and does not ask if that is right.
  --system is one that Proxmox has a template for, such as ubuntu-26.04, debian-13, fedora-43, rockylinux-10 or archlinux.
  --ip uses /24 when the bits are left out.
  --no-system-update updates no packages in the container. It does not work with a new archlinux container.
  --gateway can be left out when another container or this host already uses a gateway in the same network.
  --add-febkosq8-public-ssh-keys lets Febkosq8 log in as the user, with the SSH keys Febkosq8 owns.'

base_url='https://github.com/febkosq8/utils-scripts/releases/latest/download'
skippable='harden-ssh firewall fail2ban shell-profile login-messages quiet-messages auto-updates'
temp_sudo=/etc/sudoers.d/99-proxmox-container-setup
# Holds the private SSH keys and the list of public ones inside the container, until create-user.sh has used them.
temp_key_dir=/root/99-proxmox-container-setup-key
# The same for the GPG key and git.sh. That runs as the user, who cannot enter /root.
temp_gpg_dir=/var/lib/99-proxmox-container-setup-gpg-key
# Where the scripts run as root inside the container keep their state files.
root_state=/root/.local/state/febkosq8-utils-scripts
febkosq8_keys='github.com/febkosq8/utils-scripts/blob/main/scripts/ssh/ssh-keys.pub'

# The name in the log lines and of the state file.
state_script='proxmox-container'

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

usage() {
    printf 'Usage: %s\n' "$usage"
}

# Usage: keys_new KEYS FILE. Prints the KEYS that are on no line of FILE.
keys_new() {
    printf '%s\n' "$1" | while read -r type key comment; do
        grep -Fq -e "$type $key" "$2" || printf '%s %s %s\n' "$type" "$key" "$comment"
    done
}

# Usage: in_list LIST VALUE. LIST has one entry per line.
in_list() {
    printf '%s\n' "$1" | grep -Fxq -e "$2"
}

# Usage: one_line LIST. Prints the entries on one line, separated by spaces.
one_line() {
    printf '%s\n' "$1" | paste -sd ' ' -
}

# Usage: found_in TEXT. A lookup that runs in $() cannot call debug. It prints each text for it on a line that starts with "# ", between
# what it found. This shows those lines with debug, and sets $found to the rest.
found_in() {
    found=$(printf '%s\n' "$1" | sed '/^# /d')
    while IFS= read -r found_note; do
        [ -z "$found_note" ] || debug "$found_note"
    done <<EOF
$(printf '%s\n' "$1" | sed -n 's/^# //p')
EOF
}

# Usage: option_hint OPTION. Prints which option is missing, but not in a question, where the answer is just typed.
option_hint() {
    can_ask || printf ' The option is %s.' "$1"
}

# Usage: guest_find ID. Looks for the guest that has this ID. Sets $guest_is to container, to vm, or to elsewhere for a container on
# $guest_node, another node of the cluster. Sets $guest_name and $guest_system too. Returns 1 when there is no such guest.
guest_find() {
    guest_is='' guest_name='' guest_system='' guest_node=''
    in_range "$1" 100 999999999 || return 1
    for guest_config in "/etc/pve/lxc/$1.conf" "/etc/pve/qemu-server/$1.conf" /etc/pve/nodes/*/lxc/"$1.conf" /etc/pve/nodes/*/qemu-server/"$1.conf"; do
        [ -e "$guest_config" ] || continue
        case $guest_config in
            */qemu-server/*) guest_is=vm ;;
            */nodes/*) guest_is=elsewhere guest_node=${guest_config%/lxc/*} guest_node=${guest_node##*/} ;;
            *) guest_is=container ;;
        esac
        # Snapshots and pending changes follow the first [section]. The name is text from others, so it is cleaned.
        guest_name=$(sed -n '/^\[/q; s/^hostname: //p; s/^name: //p' "$guest_config" 2>/dev/null | tr -cd 'A-Za-z0-9._-')
        guest_name=${guest_name:-$none_text}
        guest_system=$(sed -n '/^\[/q; s/^ostype: //p' "$guest_config" 2>/dev/null | tr -cd 'A-Za-z0-9._-')
        return 0
    done
    return 1
}

# The checks. Each one prints what is wrong with the value, or nothing.

# A container of this host is fine too, as it can be set up again. So look with guest_find before anything is created.
check_id() {
    if ! in_range "$1" 100 999999999; then
        printf "Not a valid container ID: '%s'. Use a number from 100 to 999999999.\n" "$1"
    elif guest_find "$1"; then
        case $guest_is in
            vm) printf "ID '%s' is the VM '%s', and this script only sets up containers. To set up that VM again, run this script inside it: %s/setup-machine.sh\n" "$1" "$guest_name" "$base_url" ;;
            elsewhere) printf "Container '%s' ('%s') is on the node '%s'. To set it up again, run this script on that node. Or choose another ID.\n" "$1" "$guest_name" "$guest_node" ;;
            *)
                if [ -n "$new_only" ]; then
                    printf "Container '%s' ('%s') already exists, and these options are only for a new container: %s. Leave them out, or choose another ID.\n" "$1" "$guest_name" "$new_only"
                elif [ "$setup_again" -eq 0 ] && ! can_ask; then
                    printf "Container '%s' ('%s') already exists. To set it up again, add --setup-again. Or choose another ID.\n" "$1" "$guest_name"
                fi ;;
        esac
    elif [ "$setup_again" -eq 1 ]; then
        printf "There is no container '%s' to set up again. Give the ID of one on %s, or leave out --setup-again.\n" "$1" "$this_host"
    elif ! pvesh get /cluster/nextid --vmid "$1" >/dev/null 2>&1; then
        printf "ID '%s' is already in use. Choose another.\n" "$1"
    fi
}

check_hostname() {
    printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$' ||
        printf "Not a valid host name: '%s'. Use up to 63 letters, digits and hyphens.\n" "$1"
}

check_system() {
    # Its template lacks an SSH server, and Arch supports a new package only together with a full update.
    if [ "$1$no_system_update" = archlinux1 ]; then
        echo "A new Arch Linux container needs a full update to work, so --no-system-update cannot be used with it. Choose another system, or leave the option out."
        return 0
    fi
    in_list "$systems" "$1" || printf "No usable template for the system '%s'. Choose one of: %s\n" "$1" "$(one_line "$systems")"
}

check_template_storage() {
    in_list "$template_storages" "$1" ||
        printf "Storage '%s' cannot hold templates. Choose one of: %s\n" "$1" "$(one_line "$template_storages")"
}

check_storage() {
    in_list "$disk_storages" "$1" ||
        printf "Storage '%s' cannot hold container disks. Choose one of: %s\n" "$1" "$(one_line "$disk_storages")"
}

check_disk() {
    in_range "$1" 1 999999 || printf "Not a disk size: '%s'. Use a whole number of GB, from 1.\n" "$1"
}

# Proxmox itself sets the limits for cores and memory.
check_cores() {
    in_range "$1" 1 8192 || printf "Not a number of cores: '%s'. Use a whole number from 1 to 8192.\n" "$1"
}

check_memory() {
    if in_range "$1" 16 999999999; then return 0; fi
    if [ "$size_unit" = GB ]; then set -- "$size_typed" 1; else set -- "$1" 16; fi
    printf "Not a memory size: '%s'. Use a whole number of %s, from %s.\n" "$1" "$size_unit" "$2"
}

check_swap() {
    if in_range "$1" 0 999999999; then return 0; fi
    [ "$size_unit" = MB ] || set -- "$size_typed"
    printf "Not a swap size: '%s'. Use a whole number of %s, or 0 for none.\n" "$1" "$size_unit"
}

check_bridge() {
    in_list "$bridges" "$1" || printf "There is no network bridge called '%s'. Choose one of: %s\n" "$1" "$(one_line "$bridges")"
}

check_vlan() {
    if [ -z "$1" ]; then
        echo 'Give a VLAN tag from 1 to 4094. For no VLAN, press $ to go back and answer no.'
    elif ! in_range "$1" 1 4094; then
        printf "Not a VLAN tag: '%s'. Use a number from 1 to 4094.\n" "$1"
    fi
}

# Usage: mac_form ADDRESS. Prints a MAC address the way Proxmox stores it, in capitals and with : between the pairs.
mac_form() {
    printf '%s\n' "$1" | tr 'a-f-' 'A-F:'
}

# Usage: mac_owner ADDRESS. Prints which container or VM of this host or its cluster has this MAC address, or nothing. ADDRESS is in the
# form of mac_form.
mac_owner() {
    mac_wanted=$1
    set --
    # This host is also one of the nodes. It goes first, as its guests need no host name.
    for value in /etc/pve/lxc/*.conf /etc/pve/qemu-server/*.conf /etc/pve/nodes/*/lxc/*.conf /etc/pve/nodes/*/qemu-server/*.conf; do
        [ ! -r "$value" ] || set -- "$@" "$value"
    done
    [ $# -gt 0 ] || return 0
    # A container has hwaddr=ADDRESS, and a VM has the model of its card in front, such as virtio=ADDRESS.
    awk -v wanted="$mac_wanted" '
        function clean(text) { gsub(/[^A-Za-z0-9:._-]/, "", text); return text }
        FNR == 1 { section = 0; name = "" }
        # Snapshots and pending changes follow the first [section].
        /^\[/ { section = 1 }
        section { next }
        /^(host)?name: / { name = clean($2) }
        /^net[0-9]+: / {
            count = split($2, part, ",")
            for (i = 1; i <= count; i++) {
                sub(/^[^=]*=/, "", part[i])
                if (toupper(part[i]) != wanted) continue
                depth = split(FILENAME, folder, "/")
                sub(/\.conf$/, "", folder[depth])
                printf "%s \047%s\047", (folder[depth - 1] == "lxc" ? "container" : "VM"), folder[depth]
                if (name != "") printf " (\047%s\047)", name
                if (folder[depth - 3] == "nodes") printf " on host \047%s\047", folder[depth - 2]
                print ""
                exit
            }
        }
    ' "$@" 2>/dev/null || :
}

check_mac_address() {
    if [ -z "$1" ]; then
        echo 'Give a MAC address, such as 02:00:00:00:00:10. For one that Proxmox makes, press $ to go back and answer no.'
        return 0
    elif ! printf '%s\n' "$1" | grep -Eq '^[0-9A-Fa-f]{2}([:-][0-9A-Fa-f]{2}){5}$'; then
        printf "Not a MAC address: '%s'. Use six pairs of the digits 0-9 and A-F, with : or - between them, such as 02:00:00:00:00:10.\n" "$1"
        return 0
    fi
    mac_checked=$(mac_form "$1")
    case $mac_checked in
        00:00:00:00:00:00) printf "MAC address '%s' has only zeros, so no device can use it. Use one such as 02:00:00:00:00:10.\n" "$1" ;;
        ?[13579BDF]*) printf "MAC address '%s' is for a group of devices, not for one. Its second digit must be 0, 2, 4, 6, 8, A, C or E.\n" "$1" ;;
        *)
            mac_user=$(mac_owner "$mac_checked")
            [ -z "$mac_user" ] || printf "MAC address '%s' is already used by %s. Two devices with the same one break each other's network. Choose another.\n" \
                "$mac_checked" "$mac_user" ;;
    esac
}

check_ip() {
    if [ "$1" = dhcp ]; then
        [ -z "$gateway" ] || echo "A gateway needs a fixed address, such as 192.168.1.50/24, not dhcp."
    elif ! is_ipv4 "$1" && { ! is_ipv4 "${1%/*}" || ! in_range "${1##*/}" 1 32; }; then
        printf "Not a valid address: '%s'. Use <address>[/<bits>], such as 192.168.1.50, or dhcp. Without the bits, /24 is used.\n" "$1"
    fi
}

# Usage: ip_with_bits ADDRESS. Sets $answer to it, with /24 behind a plain address. Call it after check_ip.
ip_with_bits() {
    answer=$1
    case $1 in
        ''|dhcp|*/*) ;;
        *) answer=$1/24; log "No '/bits' given, so this uses '$answer'." ;;
    esac
}

# Usage: ip_line QUESTION DEFAULT CHECK. The part of ask that reads the answer, so that going back shows it with the bits.
ip_line() {
    ask_line "$@"
    ip_with_bits "$answer"
}

check_gateway() {
    if [ -z "$1" ]; then
        echo "A fixed address needs a gateway, such as 192.168.1.1.$(option_hint '--gateway <gatewayAddress>')"
    elif ! is_ipv4 "$1"; then
        printf "Not a valid gateway: '%s'. Use an address such as 192.168.1.1.\n" "$1"
    elif [ "$1" = "${ip%/*}" ]; then
        echo "The gateway cannot be the address of the container itself."
    fi
}

check_dns() {
    is_ipv4 "$1" || is_ipv6 "$1" || printf "Not a valid DNS server: '%s'. Use an address such as 1.1.1.1.\n" "$1"
}

# Usage: check_skip STEPS.
check_skip() {
    set -f
    for step in $1; do
        case " $skippable " in
            *" $step "*) ;;
            *) printf "Cannot skip '%s'. Steps you can skip: %s\n" "$step" "$skippable"; return 0 ;;
        esac
    done
}

# Usage: set_picks SCRIPTS. Turns on the scripts of the list that are in SCRIPTS, and turns off the others.
set_picks() {
    for step in $picks_offered; do
        pick=0
        case " $1 " in *" $step "*) pick=1 ;; esac
        case $step in
            git) git=$pick ;;
            tailscale) tailscale=$pick ;;
            docker) docker=$pick ;;
            node) node=$pick ;;
            cloudflared) cloudflared=$pick ;;
            vscode-tunnel) vscode_tunnel=$pick ;;
            *) [ "$pick" -eq 1 ] || skip="$skip $step" ;;
        esac
    done
}

# Usage: needs_script RUNS NEED OPTION VALUE. RUNS is 1 when the script of this option runs.
needs_script() {
    [ -z "$4" ] || [ "$1" -eq 1 ] || printf '%s needs %s.%s\n' "$3" "${2%%. The option is *}" "$(case $2 in *' The option is '*) option_hint "${2##* }" ;; esac)"
}

# Usage: check_picks SCRIPTS. An option for a script that does not run would do nothing. This also runs in a subshell, so
# what it sets is gone afterwards. An option that turns something off, which gives a 0, is fine without its script.
check_picks() {
    set_picks "$1"
    {
        runs=$(count_kept harden-ssh) need='the harden-ssh step'
        needs_script "$runs" "$need" --ssh-port "$ssh_port"
        needs_script "$runs" "$need" --ssh-allow-root-login "$allow_root"
        needs_script "$runs" "$need" --ssh-allow-password-login "$allow_password"
        needs_script "$runs" "$need" --ssh-max-login-tries "$max_tries"
        needs_script "$runs" "$need" --ssh-block-forwarding "$block_forwarding"
        needs_script "$runs" "$need" --ssh-allow-x11-forwarding "$allow_x11"
        runs=$(count_kept firewall) need='the firewall step'
        needs_script "$runs" "$need" --firewall-allow-ports "$open_ports"
        needs_script "$runs" "$need" --firewall-interface "$interfaces"
        needs_script "$runs" "$need" --firewall-forward-tailscale "$forward"
        need='Tailscale. The option is --tailscale'
        needs_script "$tailscale" "$need" --firewall-forward-tailscale "$forward"
        case " $interfaces " in *' tailscale0 '*) needs_script "$tailscale" "$need" '--firewall-interface tailscale0' 1 ;; esac
        needs_script "$tailscale" "$need" --tailscale-routes "$routes"
        needs_script "$tailscale" "$need" --tailscale-exit-node "$exit_node"
        needs_script "$tailscale" "$need" --tailscale-accept-routes "$accept_routes"
        runs=$(count_kept fail2ban) need='the fail2ban step'
        needs_script "$runs" "$need" --fail2ban-never-ban "$never_ban"
        needs_script "$runs" "$need" --fail2ban-never-ban-tailscale "$never_ban_tailscale"
        needs_script "$tailscale" 'Tailscale. The option is --tailscale' --fail2ban-never-ban-tailscale "$never_ban_tailscale"
        needs_script "$runs" "$need" --fail2ban-ban-after-failed-logins "$ban_after"
        needs_script "$runs" "$need" --fail2ban-ban-duration "$ban_time"
        needs_script "$(count_kept shell-profile)" 'the shell-profile step' --zsh "${zsh#0}"
        runs=$(count_kept auto-updates) need='the auto-updates step'
        needs_script "$runs" "$need" --auto-updates-reboot-at "$reboot_at"
        needs_script "$runs" "$need" --auto-updates-reboot-after "$reboot_after"
        needs_script "$runs" "$need" --auto-updates-no-reboot "$no_reboot"
        needs_script "$docker" 'Docker. The option is --docker' --docker-without-sudo "${docker_no_sudo#0}"
        needs_script "$node" 'Node.js. The option is --node' --node-version "$node_version"
        needs_script "$git" 'Git. The option is --git' --git-use-github-ssh "${github_ssh#0}"
    } | head -n 1
}

# Like every check, it runs in a shell of its own, so what it sets is gone afterwards.
check_key_file() {
    [ -n "$1" ] || return 0
    say_off=1
    public_keys_read_file "$1"
    [ -z "$problem" ] || printf '%s\n' "$problem"
}

# Reads the keys of the file $key_file into $file_keys, with their own comments.
file_fetch() {
    file_keys=
    [ -n "$key_file" ] || return 0
    public_keys_read_file "$key_file"
    [ -z "$problem" ] || fail "$problem"
    keys_show
    file_keys=$fetched
}

# Reads Febkosq8's own keys into $febkosq8_notes. create-user.sh reads them again inside the container, but then adds only those in the list
# that it gets from here.
febkosq8_fetch() {
    problem='' febkosq8_notes=
    keys_fetch_once "$base_url/ssh-keys.pub" "$febkosq8_keys" -L --max-redirs 5 --proto-redir '=https'
    [ -n "$fetched" ] || return 0
    keys_show
    febkosq8_notes=$fetched_notes
}

# Prints the keys of all chosen sources as rows for key_table. For a key from more places, the first one counts. Febkosq8's come last, as
# root of the container gets the keys of the other sources, also one that Febkosq8 has too.
source_rows() {
    url_host=${url#https://}
    key_rows File "$file_keys"
    [ -z "$url" ] || key_rows "${url_host%%[/?#]*}" "$url_notes"
    [ -z "$github" ] || key_rows GitHub "$github_notes"
    [ "$add_febkosq8_ssh_keys" != 1 ] || key_rows Febkosq8 "$febkosq8_notes"
}

# Usage: check_sources SOURCES. harden-ssh would lock out a user without a key. Root does not get Febkosq8's keys.
check_sources() {
    ! skipped harden-ssh || return 0
    if [ -z "$1$key_file$github$url" ] && [ "$add_febkosq8_ssh_keys" != 1 ]; then
        ! can_ask || { printf "With harden-ssh, '%s' needs an SSH key. Tick at least one row and give its keys. If you have no key, stop with Ctrl-C, start again and untick harden-ssh.\n" "$user"; return 0; }
        printf "With harden-ssh, '%s' needs an SSH key. Choose where it comes from. The options are --add-file-public-ssh-keys <pathToPublicKeys>, --github-user <githubNameOrUrl> with --add-github-user-public-ssh-keys, --add-url-public-ssh-keys <urlToPublicKeys> and --add-febkosq8-public-ssh-keys, or --skip harden-ssh.\n" "$user"
    elif [ "$allow_root" = 1 ] && [ -z "$key_file$github$url" ]; then
        case " $1 " in
            *' file '*|*' github '*|*' url '*) ;;
            *) ! can_ask || { echo "Root logins are on, so root needs an SSH key from a file, GitHub or the web. Tick one of those."; return 0; }
                echo "With --ssh-allow-root-login, root needs an SSH key. The options are --add-file-public-ssh-keys <pathToPublicKeys>, --github-user <githubNameOrUrl> with --add-github-user-public-ssh-keys and --add-url-public-ssh-keys <urlToPublicKeys>." ;;
        esac
    fi
}

# Usage: check_ticked_keys NAMES. The same for the keys that stay ticked in the list of key_tick.
check_ticked_keys() {
    ! skipped harden-ssh || return 0
    if [ -z "$1" ]; then
        printf "With harden-ssh, '%s' needs an SSH key. Tick at least one.\n" "$user"
    elif [ "$allow_root" = 1 ] && ! printf '%s\n' "$key_table_text" |
        awk -F '\t' -v on=" $1 " '$1 != "" && index(on, " " $1 " ") && $4 != "Febkosq8" { found = 1 } END { exit !found }'; then
        echo "Root logins are on, so root needs an SSH key that is not from Febkosq8. Tick one of those too."
    fi
}

# Takes the keys without a tick out of every source. A source without any key left then counts as not chosen.
keys_drop() {
    file_keys=$(printf '%s\n' "$file_keys" | keys_without "$key_off")
    github_keys=$(printf '%s\n' "$github_keys" | keys_without "$key_off")
    github_notes=$(printf '%s\n' "$github_notes" | keys_without "$key_off")
    url_keys=$(printf '%s\n' "$url_keys" | keys_without "$key_off")
    url_notes=$(printf '%s\n' "$url_notes" | keys_without "$key_off")
    febkosq8_notes=$(printf '%s\n' "$febkosq8_notes" | keys_without "$key_off")
    [ -n "$file_keys" ] || key_file=
    [ -n "$github_keys" ] || github=
    [ -n "$url_keys" ] || url=
    [ -n "$febkosq8_notes" ] || add_febkosq8_ssh_keys=
}

check_timezone() {
    # Some systems leave their own current zone out of the list.
    [ -z "$1" ] || [ "$1" = "$host_timezone" ] || timedatectl list-timezones | grep -Fxq -e "$1" ||
        printf "Not a time zone: '%s'. Use one such as Europe/London. List them with: timedatectl list-timezones\n" "$1"
}

check_ssh_port() {
    in_range "$1" 1 65535 || printf "Not a valid SSH port: '%s'. Use a number from 1 to 65535.\n" "$1"
}

# Sets $host_ssh_ports to the ports that SSH on this host uses, with spaces between them. The first one is $host_ssh_port, the default for
# a new container. That is 22 when there is none, such as without an SSH server.
host_ssh_read() {
    show_read sshd -T
    host_ssh_ports=$(sshd -T 2>/dev/null | awk 'tolower($1) == "port" && !seen[$2]++ { printf "%s%s", (count++ ? " " : ""), $2 }') || host_ssh_ports=
    host_ssh_port=${host_ssh_ports%% *}
    if [ -n "$host_ssh_port" ]; then
        debug "SSH on $this_host uses port '$host_ssh_ports', so '$host_ssh_port' is the default for the container."
    else
        host_ssh_port=22
        debug "Could not read an SSH port of $this_host, so '22' is the default for the container."
    fi
}

# Asks for the SSH port of the container. The list has the port of this host, 22 and the other ports of this host.
ask_ssh_port() {
    entries=$(echo "$host_ssh_port 22 $host_ssh_ports" | awk -v used=" $host_ssh_ports " -v host="$this_machine" '{
        for (i = 1; i <= NF; i++) {
            if (seen[$i]++) continue
            if ($i != 22) text = "T" substr(host, 2)
            else text = "Standard port" (index(used, " 22 ") ? " and " host : "")
            print $i "\t" text
        } }')
    table_rows 'Port|Used by' "$entries
Other	-"
    # Not saved for the next run, as the port of this host is the default then too.
    choose_table "SSH port of the container" "$host_ssh_port" "$(row_values)" "$table_head"
    [ "$answer" != other ] || ask "SSH port of the container" "$host_ssh_port" check_ssh_port
}

check_git_name() {
    [ -n "$1" ] || { can_ask && echo "Git needs a name."; } || echo "Git needs a name. The option is --git-name <gitName>."
}

check_git_email() {
    if [ -z "$1" ] && can_ask; then
        echo "Git needs an email."
    elif [ -z "$1" ]; then
        echo "Git needs an email. The option is --git-email <gitEmail>."
    elif ! printf '%s\n' "$1" | grep -Eq '^[^@[:space:]]+@[^@[:space:]]+$'; then
        printf "Not an email address: '%s'. Use one such as you@example.com.\n" "$1"
    fi
}

check_tries() {
    in_range "$1" 1 10 || printf "Not a number of login tries: '%s'. Use a whole number from 1 to 10.\n" "$1"
}

# Usage: check_interfaces NAMES. SSH on the main network must never be lost, so eth0 is always one of them.
check_interfaces() {
    set -f
    for value in $1; do
        case $value in
            eth0|tailscale0) ;;
            *) printf "Not a network interface of the container: '%s'. Use eth0 or tailscale0.\n" "$value"; return 0 ;;
        esac
    done
    case " $1 " in *' eth0 '*) ;; *) echo "SSH must stay open on the main network, so also use --firewall-interface eth0." ;; esac
}

check_failed_logins() {
    in_range "$1" 1 999999999 || printf "Not a number of failed logins: '%s'. Use a whole number, from 1.\n" "$1"
}

check_duration() {
    printf '%s\n' "$1" | grep -Eq '^[1-9][0-9]{0,4}[mhd]$' ||
        printf "Not a ban time: '%s'. Use a number with m, h or d, such as 30m, 1h or 7d.\n" "$1"
}

# The to-do script gets these ranges, so nothing else may pass.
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

check_minutes() {
    in_range "$1" 1 1440 || printf "Not a number of minutes: '%s'. Use a whole number from 1 to 1440.\n" "$1"
}

# Usage: check_open_ports PORTS. In the table the row can say edit, and then get an empty answer.
check_open_ports() {
    [ -z "$1" ] || check_ports "$1"
}

# The settings tables. Each picked script that has something to set gets one, after the list of scripts.

# Usage: setting_row NAME FLAG GIVEN [NOW] [TEXT] [VALUE]. Adds a row to the table. GIVEN is what the option FLAG set already, and
# then there is no row, and it returns 1. VALUE is one word that no other row of the table has. Without it, that is the first
# word of NAME.
setting_row() {
    if [ -n "$3" ]; then
        settings_given="$settings_given$1	$2	$3
"
        return 1
    fi
    settings_word=${6:-${1%% *}}
    settings_words="$settings_words${settings_words:+ }$settings_word"
    settings_rows="$settings_rows$1	$4	$5
"
}

# Usage: setting NAME FLAG GIVEN NOW TEXT [VALUE]. A row for a value. NOW is used, unless the row says edit.
setting() {
    ! setting_row "$@" || settings_edits="$settings_edits $settings_word"
}

# Usage: switch NAME FLAG GIVEN on|off TEXT [VALUE] [NOW]. A row that is on or off, and how it starts. GIVEN is yes or no. NOW is
# shown while it is on, in place of On.
switch() {
    ! setting_row "$1" "$2" "$3" "${7-}" "$5" "${6-}" || [ "$4" = off ] || settings_on="$settings_on $settings_word"
}

# Usage: yes_no VALUE. Prints yes for 1, no for 0, and nothing for a setting that no option gave.
yes_no() {
    case $1 in 1) echo yes ;; 0) echo no ;; esac
}

# Usage: flag_of NAME VALUE. Prints the option that gave VALUE: --no-NAME for 0, or else --NAME.
flag_of() {
    case $2 in 0) echo "--no-$1" ;; *) echo "--$1" ;; esac
}

# Usage: given LABEL FLAG VALUE. Returns 1 when the option FLAG gave no value, so that the question comes. Or else it says so.
given() {
    [ -n "$3" ] && from_flag "$@"
}

# Usage: host_addresses. Lists the IPv4 addresses this host has on the bridge of the container, and on the interface of its
# default route. The host logs in to a container on another network from the second one.
host_addresses() {
    for value in "$bridge" "$(ip route show default 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { sub(/@.*/, "", $(i + 1)); print $(i + 1); exit } }')"; do
        [ -z "$value" ] || ip -br -4 addr show dev "$value" 2>/dev/null || :
    done | awk '{ for (i = 3; i <= NF; i++) if (sub(/\/.*/, "", $i) && !seen[$i]++) print $i }'
}

# Usage: settings_of SCRIPT. Sets $settings_title, $settings_rows, $settings_words (the values of the rows), $settings_edits (the ones
# for a value), $settings_on (what is on or on edit at first) and $settings_check. No rows means that there is nothing to ask.
# A row should fit on one line of 80 columns: 68 characters for the longest name, the longest value, two spaces after each, and the text.
# A longer cell goes on below itself.
settings_of() {
    settings_rows='' settings_words='' settings_edits='' settings_given='' settings_on='' settings_check=check_anything
    case $1 in
        harden-ssh)
            ! skipped harden-ssh || return 0
            settings_title='SSH settings'
            # With only Febkosq8's keys, root has no key to log in with.
            [ -z "$key_file$github$url$allow_root" ] || switch 'Root login' --ssh-allow-root-login "${allow_root:+yes}" off 'Lets your key log in as root. Full power'
            switch 'Password login' --ssh-allow-password-login "${allow_password:+yes}" off 'No key needed, but anyone can guess it'
            setting 'SSH port' --ssh-port "$ssh_port" "$host_ssh_port" 'The door for SSH. Another cuts login spam'
            setting 'Login tries' --ssh-max-login-tries "$max_tries" 3 'Wrong tries before SSH hangs up, keys too'
            # Either of the two settles the other.
            if [ -n "$block_forwarding" ]; then
                switch 'Block forwarding' --ssh-block-forwarding yes off ''
                switch 'X11 forwarding' --ssh-block-forwarding no off ''
            elif [ -n "$allow_x11" ]; then
                switch 'Block forwarding' --ssh-allow-x11-forwarding no off ''
                switch 'X11 forwarding' --ssh-allow-x11-forwarding yes off ''
            else
                switch 'Block forwarding' '' '' off 'Safer, but tunnels and VS Code Remote stop'
                switch 'X11 forwarding' '' '' off 'See its programs on your screen. Less safe'
            fi ;;
        firewall)
            ! skipped firewall || return 0
            settings_title='Firewall settings'
            setting 'Extra ports' --firewall-allow-ports "$open_ports" "$none_text" 'Others can reach an app, like a website'
            [ "$tailscale" -eq 1 ] || return 0
            switch 'SSH over Tailscale' --firewall-interface "$( [ -z "$interfaces" ] || case " $interfaces " in *' tailscale0 '*) echo yes ;; *) echo no ;; esac)" on 'Log in from any device in your Tailscale'
            # Without the option there is no row, as Tailscale's own firewall rules are on in a new container and let its traffic through.
            [ -z "$forward" ] || switch 'Forward Tailscale' --firewall-forward-tailscale yes off '' ;;
        fail2ban)
            ! skipped fail2ban || return 0
            settings_title='Fail2Ban settings'
            setting 'Failed logins' --fail2ban-ban-after-failed-logins "$ban_after" 3 'Wrong logins before a lockout'
            setting 'Ban time' --fail2ban-ban-duration "$ban_time" 1h 'How long the lockout lasts'
            if [ "$never_ban_host_on" -eq 0 ]; then
                switch 'Never ban this host' --no-fail2ban-never-ban-host no off ''
            elif [ -n "$never_ban_host" ]; then
                switch 'Never ban this host' '' '' on 'Proxmox can always log in' Host "$(note_list "$never_ban_host")"
            fi
            [ "$tailscale" -eq 0 ] ||
                switch 'Never ban Tailscale' --fail2ban-never-ban-tailscale "${never_ban_tailscale:+yes}" off 'No lockout for your other devices' Tailscale
            setting 'Never ban others' --fail2ban-never-ban "${never_ban# }" "$none_text" 'Add your PC, in case of typos' Others ;;
        tailscale)
            [ "$tailscale" -eq 1 ] || return 0
            settings_title='Tailscale settings'
            # In brackets is the flag of "tailscale set" that the row uses.
            setting 'Subnet routes (--advertise-routes)' --tailscale-routes "$routes" "$none_text" 'Share your home networks'
            switch 'Exit node (--advertise-exit-node)' --tailscale-exit-node "${exit_node:+yes}" off 'Others go online here'
            switch 'Accept routes (--accept-routes)' --tailscale-accept-routes "${accept_routes:+yes}" off 'Use what others share' ;;
        docker)
            [ "$docker" -eq 1 ] || return 0
            settings_title='Docker settings'
            switch 'Docker without sudo' "$(flag_of docker-without-sudo "$docker_no_sudo")" "$(yes_no "$docker_no_sudo")" on 'Less typing, but gives root power' ;;
        node)
            [ "$node" -eq 1 ] || return 0
            settings_title='Node.js settings'
            setting 'Version' --node-version "$node_version" 'lts/*' 'lts/* is the newest that gets fixes for years'
            switch 'pnpm' "$(flag_of pnpm "$pnpm")" "$(yes_no "$pnpm")" on 'Adds packages faster than npm and saves disk space'
            switch 'PM2' --pm2 "${pm2:+yes}" off 'Keeps your apps running, also after a crash' ;;
        git)
            [ "$git" -eq 1 ] || return 0
            settings_title='Git settings' settings_check=check_git
            setting 'Name' --git-name "$git_name" "${profile_name:-$none_text}" 'Public name on your commits'
            setting 'Email' --git-email "$git_email" "${profile_email:-$none_text}" 'Public. Links commits to you'
            [ -n "$profile_name" ] || settings_on=Name
            [ -n "$profile_email" ] || settings_on="$settings_on Email"
            # Without a key, Git could not reach GitHub at all.
            if [ -n "$private_keys" ]; then
                switch 'GitHub over SSH' "$(flag_of git-use-github-ssh "$github_ssh")" "$(yes_no "$github_ssh")" on 'No password. GitHub must know your key'
            else
                switch 'GitHub over SSH' "$(flag_of git-use-github-ssh "$github_ssh")" "$(yes_no "$github_ssh")" off 'Leave off: you copied no private SSH key'
            fi ;;
        shell-profile)
            ! skipped shell-profile || return 0
            settings_title='Shell settings'
            switch 'zsh' "$(flag_of zsh "$zsh")" "$(yes_no "$zsh")" on 'Suggests commands as you type. Off keeps Bash' ;;
        auto-updates)
            ! skipped auto-updates && [ "$system" != archlinux ] || return 0
            settings_title='Automatic update settings' settings_check=check_restart
            switch 'Restart if needed' "--auto-updates-${no_reboot:+no-reboot}${reboot_at:+reboot-at}${reboot_after:+reboot-after}" \
                "${no_reboot:+no}${reboot_at:+yes}${reboot_after:+yes}" on 'If an update needs it, at the time below'
            [ -n "$no_reboot$reboot_at" ] || setting 'Minutes to wait' --auto-updates-reboot-after "${reboot_after:+$reboot_after min}" '20 min' 'Restarts this long after the update' Wait
            [ -n "$no_reboot$reboot_after" ] || setting 'At a set time' --auto-updates-reboot-at "$reboot_at" "$none_text" 'Waits for this time instead, like 03:45' Fixed ;;
    esac
}

# Usage: settings_debug WHEN. Notes every setting of the table that settings_of made, with its value.
settings_debug() {
    debug "$settings_title $1: $({
        printf '%s' "$settings_given" | awk -F '\t' '{ print $1 "\t" ($3 == "yes" ? "on" : $3 == "no" ? "off" : $3) }'
        printf '%s' "$settings_rows" | awk -F '\t' -v words="$settings_words" -v on="$settings_on" '
            BEGIN { split(words, word, " ") }
            { now = $2 }
            index(" " on " ", " " word[NR] " ") { if (now == "") now = "on" }
            { print $1 "\t" (now == "" ? "off" : now) }'
    } | awk -F '\t' -v none="$none_text" '{ printf "%s%s %s", (NR > 1 ? ", " : ""), $1, ($2 == none ? none : "\047" $2 "\047") }')."
}

# Usage: check_git TICKED. A name or email that is not known yet must be typed.
check_git() {
    case "${git_name:+Name }${profile_name:+Name }$1 " in *'Name '*) ;; *) echo "Git needs a name. Switch Name to edit, to type it."; return 0 ;; esac
    case "${git_email:+Email }${profile_email:+Email }$1 " in *'Email '*) ;; *) echo "Git needs an email. Switch Email to edit, to type it." ;; esac
}

# Usage: check_restart TICKED.
check_restart() {
    case " $1 " in
        *' Restart '*) ;;
        *' Wait '*|*' Fixed '*) echo "Without a restart, its time does nothing. Switch 'Restart if needed' on, or switch 'Minutes to wait' and 'At a set time' back to keep." ;;
    esac
}

# Usage: settings_set SCRIPT WORDS TICKED. WORDS are the rows of the table. Takes over each one, and asks for its value.
settings_set() {
    for word in $2; do
        on=
        case " $3 " in *" $word "*) on=1 ;; esac
        case $1:$word:$on in
            harden-ssh:Root:*) allow_root=$on ;;
            harden-ssh:Password:*) allow_password=$on ;;
            harden-ssh:SSH:1) ask_ssh_port; ssh_port=$answer ;;
            harden-ssh:Login:1) save_as='login-tries'; ask "Login tries per connection, from 1 to 10. Each key your SSH program offers counts as one" 3 check_tries; max_tries=$answer ;;
            harden-ssh:Block:*) block_forwarding=$on ;;
            harden-ssh:X11:1)
                # Both can be on. The safe one wins.
                if [ -z "$block_forwarding" ]; then allow_x11=1; else log "SSH forwarding is blocked, so X11 forwarding stays off."; fi ;;
            firewall:Extra:1) save_as='open-ports'; ask "Ports that other devices can reach, such as 80 for a website. Put commas between them, and /udp behind a UDP one, such as 80,443,51820/udp. Leave empty for none" '' check_open_ports; open_ports=$answer ;;
            firewall:SSH:) interfaces=' eth0' ;;
            fail2ban:Failed:1) save_as='failed-logins'; ask "Failed logins before a ban" 3 check_failed_logins; ban_after=$answer ;;
            fail2ban:Ban:1) save_as='ban-time'; ask "Ban time, such as 30m, 1h or 7d" 1h check_duration; ban_time=$answer ;;
            fail2ban:Host:) never_ban_host='' never_ban_host_on=0 ;;
            fail2ban:Tailscale:*) never_ban_tailscale=$on ;;
            fail2ban:Others:1)
                also=
                [ -z "$never_ban_host" ] || also='. They come on top of this Proxmox host'
                save_as='never-ban'
                ask "Addresses to never ban, separated by spaces$also. Leave empty for none" '' check_addresses; never_ban=$answer ;;
            tailscale:Subnet:1) save_as=routes; ask "Networks to share, separated by commas. Leave empty for none" '' check_routes; routes=$answer ;;
            tailscale:Exit:*) exit_node=$on ;;
            tailscale:Accept:*) accept_routes=$on ;;
            docker:Docker:*) docker_no_sudo=${on:-0} ;;
            node:Version:1) save_as='node-version'; ask "Node.js version. lts/* is the newest long-term version" 'lts/*' check_version; node_version=$answer ;;
            node:pnpm:*) pnpm=${on:-0} ;;
            node:PM2:*) pm2=$on ;;
            git:Name:) git_name=$profile_name ;;
            git:Name:1) save_as='git-name'; ask "Name for Git commits" "$profile_name" check_git_name; git_name=$answer ;;
            git:Email:) git_email=$profile_email ;;
            git:Email:1) save_as='git-email'; ask_git_email "Email for Git commits" "$profile_email"; git_email=$answer ;;
            git:GitHub:*) github_ssh=${on:-0} ;;
            shell-profile:zsh:*) zsh=${on:-0} ;;
            auto-updates:Restart:) no_reboot=1 ;;
            auto-updates:Wait:1)
                # Both can say edit. A fixed time at night is the safe one, so that wins.
                case " $3 " in
                    *' Fixed '*) log "The restart has a fixed time, so it does not wait some minutes after the update." ;;
                    *) save_as='reboot-after'; ask "Minutes to wait after the update, from 1 to 1440" 20 check_minutes; reboot_after=$answer ;;
                esac ;;
            auto-updates:Fixed:1) save_as='reboot-at'; ask "Time to restart if an update needs it, as <hour>:<minute>${timezone:+ in '$timezone' time}" 03:45 check_time; reboot_at=$answer ;;
        esac
    done
}

# Shows the settings tables, one after the other. Without a terminal, every setting keeps its default.
ask_settings() {
    settings_scripts='harden-ssh firewall fail2ban tailscale docker node git shell-profile auto-updates'
    settings_count=0 settings_at=0
    for script in $settings_scripts; do
        settings_of "$script"
        [ -z "$settings_rows" ] || settings_count=$((settings_count + 1))
    done
    for script in $settings_scripts; do
        settings_of "$script"
        printf '%s' "$settings_given" | while IFS=$(printf '\t') read -r label flag value; do
            # Without the title of the table, these need a longer name. The line has the option already, so the flag in brackets goes.
            case $label in
                Version) label='Node.js version' ;;
                Name) label='Git name' ;;
                Email) label='Git email' ;;
                *' (--'*) label=${label%% (--*} ;;
            esac
            from_flag "$label" "$flag" "$value"
        done
        if [ -z "$settings_rows" ]; then
            if [ -n "$settings_given" ]; then
                settings_debug 'all come from options, so there is no table'
            else
                debug "No settings table for '$script', as it does not run or has nothing to set."
            fi
            continue
        fi
        settings_debug 'at the start'
        settings_at=$((settings_at + 1))
        table_rows 'Setting|Now|What it does' "${settings_rows%?}"
        # What gives away power is never saved for the next run: root login, password login and Docker without sudo. The SSH port is not
        # saved either, so its row always starts on the port of this host.
        case $script in
            docker) save_as= ;;
            harden-ssh) save_as='settings-harden-ssh' save_without='Root Password SSH' ;;
            *) save_as=settings-$script ;;
        esac
        tick "$settings_title ($settings_at of $settings_count)" "$settings_on" "$table_body" \
            "$settings_check" "$table_head" "$settings_words" "${settings_edits# }"
        settings_set "$script" "$settings_words" "$answer"
        [ -z "$back" ] || return 0
        # What was chosen now counts as given, so this has the new values.
        settings_of "$script"
        settings_debug 'at the end'
    done
}

# Lists the private GPG keys that can sign, in the keyrings of root and the login users. The lines are for table_rows
# 'User|ID|Password|Expires|Name'. This starts no gpg-agent, and asks for no password. It also prints lines for found_in.
gpg_keys_find() {
    for gpg_user in root $(login_users | grep -vx root); do
        gpg_keys=$(home_of "$gpg_user")/.gnupg/private-keys-v1.d
        if [ ! -d "$gpg_keys" ]; then
            echo "# User '$gpg_user' has no private GPG keys: there is no folder '$gpg_keys'."
            continue
        fi
        echo "# Looked for private GPG keys of user '$gpg_user' in '$gpg_keys'."
        gpg_as "$gpg_user" gpg --batch --no-auto-check-trustdb --list-keys --with-colons --with-keygrip 2>/dev/null </dev/null | gpg_rows |
            while IFS=$(printf '\t') read -r look_id look_state look_ends look_grips _ look_name; do
                [ "$look_state" = ok ] || { echo "# GPG key '$look_id' of user '$gpg_user' does not count: '$look_state'."; continue; }
                look_locked=
                for look_grip in $look_grips; do
                    look_locked=$(gpg_as "$gpg_user" cat "$gpg_keys/$look_grip.key" 2>/dev/null </dev/null | gpg_locked)
                    [ -n "$look_locked" ] || continue
                    printf '%s\t%s\t%s\t%s\t%s\n' "$gpg_user" "$look_id" "$look_locked" "$(gpg_time "$look_ends")" "$look_name"
                    break
                done
                if [ -n "$look_locked" ]; then
                    echo "# GPG key '$look_id' of user '$gpg_user' can be copied. It has a password: '$look_locked'."
                else
                    echo "# GPG key '$look_id' of user '$gpg_user' does not count: its private part is not here."
                fi
            done
    done
}

# Usage: gpg_take FILE. Checks the key in FILE and copies it to $gpg_dir, which only root can enter. If it is wrong, $problem
# says why.
gpg_take() {
    gpg_read "$1"
    [ -z "$problem" ] || return 0
    [ -n "$gpg_dir" ] || gpg_dir=$(mktemp -d)
    (umask 077 && cat <"$1" >"$gpg_dir/key") || { problem="Could not copy '$1'."; return 0; }
    debug "The GPG key from '$1' is in the temporary folder '$gpg_dir' until the container has it."
}

# Stops the gpg-agent that gpg_export started for the user in $gpg_stop.
gpg_agent_stop() {
    [ -n "$gpg_stop" ] || return 0
    gpg_as "$gpg_stop" gpgconf --kill gpg-agent >/dev/null 2>&1 </dev/null || :
    debug "Stopped the gpg-agent that this run started for user '$gpg_stop'."
    gpg_stop=
}

# Usage: gpg_export USER ID PASSWORD. Does the same for a key in the keyring of USER. PASSWORD is yes when the key has one. Then
# gpg itself asks for it in this terminal, and protects the copy with it too.
gpg_export() {
    [ -n "$gpg_dir" ] || gpg_dir=$(mktemp -d)
    [ "$3" = no ] || log "gpg asks for the password of key '$2', unless it still remembers it. The copy keeps the same password."
    show_read gpg --armor --export-secret-keys "$2"
    state_flush
    # An agent that was not there before would stay, and remember the password for a while.
    gpg_agent=$(gpg_as "$1" gpg-connect-agent --no-autostart 'GETINFO pid' /bye 2>/dev/null </dev/null | grep '^OK') || :
    if [ -n "$gpg_agent" ]; then
        debug "User '$1' has a gpg-agent already, so it stays."
    else
        gpg_stop=$1
        debug "User '$1' has no gpg-agent yet, so the one that gpg starts is stopped after this."
    fi
    # With loopback, gpg uses this terminal. The usual window of the agent cannot open the terminal of another user.
    (umask 077 && gpg_as "$1" gpg --pinentry-mode loopback --armor --export-secret-keys "$2" </dev/null >"$gpg_dir/key") || :
    gpg_agent_stop
    gpg_read "$gpg_dir/key"
    [ -z "$problem" ] || problem="Could not get key '$2' from the keyring of '$1'.$([ "$3" = no ] || echo ' Was the password right?')"
}

gpg_keys_none() {
    log "Found no private GPG key to choose from."
}

# Asks for the GPG key that signs the user's commits. The copy is made now, as nothing can ask once the container is being made.
ask_gpg_key() {
    can_ask || return 0
    if ! gpg_ready; then
        log "GnuPG is not on $this_machine, so there is no GPG key to copy for signed commits."
        return 0
    fi
    ask_yes "Copy a GPG key to sign your commits?" n
    [ "$answer" -eq 1 ] || return 0
    # After going back, this can come again.
    if [ -z "${gpg_found+set}" ]; then
        log "Looking for private GPG keys of the users on $this_machine."
        busy_start 'Looking for keys...'
        gpg_found=$(gpg_keys_find)
        busy_stop
        found_in "$gpg_found"
        gpg_found=$found
    fi
    [ -n "$gpg_found" ] || gpg_keys_none
    while :; do
        answer='file'
        back_mark=$back_done
        if [ -n "$gpg_found" ]; then
            table_rows 'User|ID|Password|Expires|Name' "$gpg_found
File	-	-	-	-"
            # A key can be in the keyrings of two users. The first two columns of the table are the user and the ID.
            choose_table "GPG key to copy to the container" "$(printf '%s\n' "$gpg_found" | awk '{ print $2 " of " $1; exit }')" \
                "$(printf '%s\n' "$table_body" | awk '{ print ($1 == "File" ? "file" : $2 " of " $1) "\t" $0 }')" "$table_head"
            [ -z "$back" ] || return 0
        fi
        if [ "$answer" = file ]; then
            [ -n "$gpg_found" ] || ask_show=gpg_keys_none
            ask "Private GPG key file. Leave empty for none" '' check_gpg_file
            gpg_file=$answer
            [ -n "$gpg_file" ] || return 0
            gpg_copied=
            gpg_take "$gpg_file"
        else
            gpg_choice=$answer
            IFS=$(printf '\t') read -r gpg_user gpg_id gpg_password _ <<EOF
$(printf '%s\n' "$gpg_found" | awk -v key="$answer" '$2 " of " $1 == key { print; exit }')
EOF
            # After going back, a key that stays is there already. gpg would ask for its password again.
            if [ "$gpg_copied" = "$gpg_choice" ]; then
                debug "GPG key '$gpg_id' was copied before, so it is not taken from the keyring again."
                gpg_read "$gpg_dir/key"
            else
                gpg_copied=
                gpg_export "$gpg_user" "$gpg_id" "$gpg_password"
                [ -n "$problem" ] || gpg_copied=$gpg_choice
            fi
        fi
        [ -n "$problem" ] || return 0
        gpg_id='' gpg_file=''
        error "$problem"
        # An answer that did not work is not one to go back to.
        back_done=$back_mark
    done
}

# Runs after going back, as back_hook. Removes the copy of the GPG key when the answer that chose it is gone.
gpg_drop() {
    [ -n "$gpg_dir" ] && [ -z "$gpg_id" ] || return 0
    rm -rf "$gpg_dir"
    debug "Removed the copy of the GPG key in '$gpg_dir', as its question comes again."
    gpg_dir='' gpg_copied=''
}

# Runs at every end of the run.
run_ended() {
    status_stop
    gpg_agent_stop
    [ -n "$gpg_dir" ] || return 0
    [ ! -d "$gpg_dir" ] || debug "Removing the copy of the GPG key in '$gpg_dir'."
    rm -rf "$gpg_dir"
}

# Lists the network bridges of this host, without the ones Proxmox makes for its firewall.
bridges_list() {
    {
        ip -o link show type bridge | awk -F': ' '{ sub(/@.*/, "", $2); print $2 }'
        ! command -v ovs-vsctl >/dev/null 2>&1 || ovs-vsctl list-br
    } | grep -v '^fwbr' | sort -u || true
}

# Usage: storages CONTENT. Lists the active storages that can hold this content, as rows for choose_storage: name, type, free and
# total space, and the free space in KB. It also prints lines for found_in.
storages() {
    # The sizes are in KB.
    pvesm status --content "$1" 2>/dev/null | awk '
        NR > 1 && $3 != "active" { print "# Storage \047" $1 "\047 does not count: its state is \047" $3 "\047." }
        NR > 1 && $3 == "active" {
            space = "-"
            if ($4 ~ /^[0-9]+$/ && $6 ~ /^[0-9]+$/ && $4 > 0) space = sprintf("%.0f GB / %.0f GB (%.0f%%)", $6 / 1048576, $4 / 1048576, 100 * $6 / $4)
            print $1 "\t" $2 "\t" space "\t" (space == "-" ? "-" : $6)
            print "# Storage \047" $1 "\047 counts: type \047" $2 "\047, free \047" (space == "-" ? "unknown" : space) "\047."
        }'
}

# Usage: most_free ROWS. Prints the storage with the most free space, of the rows from storages. With equal or unknown sizes, that is
# local-lvm, or else the first.
most_free() {
    printf '%s\n' "$1" | awk -F '\t' '
        { free = $4 == "-" ? -1 : $4 + 0 }
        NR == 1 || free > most || (free == most && $1 == "local-lvm") { most = free; name = $1 }
        END { print name }'
}

# Lists the network bridges of this host, as rows for table_rows 'Bridge|Address|Used by'.
bridge_rows() {
    used=$(for value in /etc/pve/lxc/*.conf /etc/pve/qemu-server/*.conf; do
        [ -r "$value" ] || continue
        # Each bridge once for a guest. Snapshots follow the first [section].
        awk '/^\[/ { exit } /^net[0-9]+: / && match($0, /bridge=[^,]+/) { print substr($0, RSTART + 7, RLENGTH - 7) }' "$value" 2>/dev/null | sort -u
    done)
    for value in $bridges; do
        printf '%s\t%s\t' "$value" "$(ip -br -4 addr show dev "$value" 2>/dev/null | awk '{ address = $3 } END { print (address == "" ? "-" : address) }')"
        printf '%s\n' "$used" | awk -v name="$value" '$0 == name { n++ } END { print n + 0 (n == 1 ? " guest" : " guests") }'
    done
}

# Lists the downloaded templates on the storages for templates, each as STORAGE FILE. A storage that does not answer is left out. It also
# prints lines for found_in.
templates_list() {
    for value in $template_storages; do
        entries=$(timeout 15 pveam list "$value" 2>/dev/null) || echo "# Storage '$value' gave no list of templates, or not within 15 seconds."
        printf '%s\n' "$entries" | awk -v storage="$value" '
            sub(/:vztmpl\//, " ", $1) { print $1; count++ }
            END { print "# Templates on storage \047" storage "\047: \047" count + 0 "\047." }'
    done
}

# Prints the templates of Proxmox for the systems that the setup scripts know. Newer versions of Proxmox also list some for arm64.
# shortcut: only amd64. A host with another processor would need the templates for that one, so look at the host when someone has one.
templates_known() {
    pveam available --section system 2>/dev/null | awk '{ print $2 }' |
        grep -E '^(ubuntu-[0-9]+\.[0-9]+-standard|debian-[0-9]+-standard|fedora-[0-9]+-default|rockylinux-[0-9]+-default|archlinux-base)_.*_amd64\.' || true
}

# Lists the systems in $available, each with its newest version first, such as debian-13. The versions only come from Proxmox. Arch has none.
# The number behind a name is the lowest version, only for a system that had an OpenSSH before 8.2. That one cannot read
# /etc/ssh/sshd_config.d, where harden-ssh.sh writes its settings, so the setup would stop there.
systems_list() {
    for value in ubuntu:20.04 debian:11 fedora:0 rockylinux:9; do
        printf '%s\n' "$available" | sed -nE "s/^(${value%:*}-[0-9.]+)-.*/\1/p" | sort -t - -k 2 -unr |
            awk -F - -v lowest="${value#*:}" '$2 + 0 >= lowest + 0'
    done
    ! printf '%s\n' "$available" | grep -q '^archlinux-' || echo archlinux
}

# Prints the name of $system for people, such as Rocky Linux 10.
system_name() {
    case $system in
        ubuntu-*) echo "Ubuntu ${system#*-}" ;;
        debian-*) echo "Debian ${system#*-}" ;;
        fedora-*) echo "Fedora ${system#*-}" ;;
        rockylinux-*) echo "Rocky Linux ${system#*-}" ;;
        archlinux) echo 'Arch Linux' ;;
    esac
}

# Usage: template_of SYSTEM. Prints the newest template of this system.
template_of() {
    printf '%s\n' "$available" | grep -F "$1-" | sort -V | tail -n 1
}

# Usage: storages_with SYSTEM. Lists the storages that have the newest template of this system.
storages_with() {
    printf '%s\n' "$downloaded" | awk -v file="$(template_of "$1")" '$2 == file { print $1 }'
}

# Usage: choose_system. Shows for each system if its template is here already, and for Ubuntu if it is a long-term version.
choose_system() {
    entries=
    for value in $systems; do
        case $value in ubuntu-*) lts=No ;; *) lts=- ;; esac
        ! in_list "$lts_systems" "$value" || lts=Yes
        here=$(storages_with "$value" | sed "s/.*/'&'/" | paste -sd , - | sed 's/,/, /g')
        entries="$entries$value	$lts	${here:+Downloaded on }${here:-Needs download}
"
    done
    table_rows 'System|LTS|Template' "${entries%?}"
    debug "Default system: '$default_system'. That is the newest long-term version of Ubuntu, or else the first of the list."
    save_as=system
    choose_table "System of the container" "$default_system" "$table_body" "$table_head"
}

# Usage: choose_storage QUESTION DEFAULT ROWS.
choose_storage() {
    table_rows 'Storage|Type|Free / Total' "$(printf '%s\n' "$3" | cut -f 1-3)"
    choose_table "$1" "$2" "$table_body" "$table_head"
}

# Usage: choose_table QUESTION DEFAULT ENTRIES HEADER. A list with arrow keys is only on the screen, so this also keeps the
# table in the state file.
choose_table() {
    if can_ask && [ -n "$state_file" ] && [ -z "$say_off" ]; then
        state_flush
        state_add "$4
$(printf '%s\n' "$3" | cut -f 2)"
    fi
    choose "$@"
}

# Usage: guest_cards BRIDGE. Lists the network cards on BRIDGE that have a VLAN, of the containers and VMs of this host. A
# guest has one line for each of its VLANs: ID, VLAN, CT or VM, name, card, DHCP or Static or Unknown, and address.
guest_cards() {
    for value in /etc/pve/lxc/*.conf /etc/pve/qemu-server/*.conf; do
        [ -r "$value" ] || continue
        case $value in */lxc/*) guest_type=CT ;; *) guest_type=VM ;; esac
        guest=${value##*/}
        # Snapshots and pending changes follow the first [section]. The names are text from others, so they are cleaned.
        awk -v id="${guest%.conf}" -v type="$guest_type" -v bridge="$1" '
            function field(text, key, part, count, i) {
                count = split(text, part, ",")
                for (i = 1; i <= count; i++) if (index(part[i], key "=") == 1) return substr(part[i], length(key) + 2)
                return ""
            }
            function clean(text) { gsub(/[^A-Za-z0-9:._-]/, "", text); return text == "" ? "-" : text }
            /^\[/ { exit }
            /^(host)?name: / { name = $2 }
            /^agent: / { agent = $2 ~ /^(enabled=)?1/ }
            /^ipconfig[0-9]+: / { ip[substr($1, 9) + 0] = field($2, "ip") }
            /^net[0-9]+: / && field($2, "bridge") == bridge && field($2, "tag") ~ /^[0-9]+$/ {
                n = substr($1, 4) + 0
                tag[n] = field($2, "tag")
                if (type == "CT") { card[n] = field($2, "name"); ip[n] = field($2, "ip") }
                else { card[n] = $2; sub(/,.*/, "", card[n]); sub(/.*=/, "", card[n]) }
            }
            END {
                for (n = 0; n < 32; n++) if (n in tag && !seen[tag[n]]++) {
                    kind = "Unknown"; address = "-"
                    if (ip[n] == "dhcp") kind = "DHCP"
                    if (ip[n] ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\//) { kind = "Static"; address = ip[n]; sub(/\/.*/, "", address) }
                    print id, tag[n], type, substr(clean(name), 1, 20), (type == "CT" || agent ? clean(card[n]) : "-"), kind, address
                }
            }
        ' "$value" 2>/dev/null || :
    done
}

# Usage: container_network ID CARD. Prints the IPv4 address and the default gateway that this card has now, with - for one that it
# does not have, and then ok, off (it does not run) or late (no answer in 2 seconds). It never runs a program of the container: nsenter
# lets this host's own ip command look at the container's network.
container_network() {
    {
        # shellcheck disable=SC2016 # The inner shell expands these.
        timeout 2 sh -c 'pid=$(lxc-info -n "$1" -pH) && [ -n "$pid" ] || { echo off; exit; }
            nsenter -t "$pid" -n ip -o -4 addr show dev "$2" scope global && nsenter -t "$pid" -n ip -4 route show default dev "$2"' sh "$1" "$2" ||
            { [ $? -ne 124 ] || echo late; }
    } | awk '
        BEGIN { address = gateway = "-"; state = "ok" }
        NF == 1 { state = $1; next }
        $1 == "default" { if ($2 == "via" && gateway == "-") gateway = $3; next }
        address == "-" { address = $4; sub(/\/.*/, "", address) }
        END { print address, gateway, state }'
} 2>/dev/null </dev/null

# Prints the IPv4 address of the new container, or nothing. The hostname of Arch has no -I, so then the host looks.
container_address() {
    container_ip=$(in_container hostname -I 2>/dev/null | awk '{ print $1 }' || true)
    [ -n "$container_ip" ] || container_ip=$(guest_address "$id" CT eth0)
    printf '%s\n' "$container_ip"
}

# Usage: guest_address ID TYPE CARD. Prints the IPv4 address that this card has now, or nothing. A VM is asked through its agent.
guest_address() {
    if [ "$2" = CT ]; then
        container_network "$1" "$3" | awk '$1 != "-" { print $1 }'
    elif [ -e "/run/qemu-server/$1.pid" ]; then
        # The answer has one value per line. The card is the one with the same MAC address.
        timeout 2 qm guest cmd "$1" network-get-interfaces | awk -F '"' -v mac="$3" '
            $2 == "hardware-address" { same = tolower($4) == tolower(mac) }
            $2 == "ip-address" && address == "" && $4 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ { address = $4 }
            /[{]/ { depth++ }
            /[}]/ && --depth == 0 { if (same && address != "") { print address; exit }; same = 0; address = "" }
        '
    fi 2>/dev/null </dev/null
}

# Lists the containers and VMs of this host, each as ID STATE. One that Proxmox cannot tell in time is left out.
guest_states() {
    timeout 2 pct list | awk 'NR > 1 { print $1, $2 }' &
    # Only the full list tells a paused VM from a running one. A VM without a name is called "VM 100" there, so this counts from the end.
    timeout 2 qm list --full 1 | awk 'NR > 1 { print $1, $(NF - 3) }' &
    wait
} 2>/dev/null </dev/null

# Usage: guest_rows BRIDGE. Prints rows for table_rows 'VLAN|Used by|State|IP|Type', by VLAN, or nothing when no guest has a VLAN. It
# also prints lines for found_in.
guest_rows() {
    cards=$(guest_cards "$1")
    [ -n "$cards" ] || return 0
    states=$(guest_states) || :
    [ -n "$states" ] || echo "# Proxmox did not tell in 2 seconds which containers and VMs run."
    printf '%s\n' "$cards" | (
        # Side by side, as each lookup can take 2 seconds.
        while read -r guest tag guest_type name card kind address; do
            {
                case $(printf '%s\n' "$states" | awk -v id="$guest" '$1 == id { print $2; exit }') in
                    running) state=Running ;;
                    stopped) state=Stopped ;;
                    paused) state=Paused ;;
                    *) state=Unknown ;;
                esac
                # A guest that is off or paused has no address to look up.
                case $kind:$card:$state in
                    Static:*) echo "# $guest_type '$guest', VLAN '$tag': address '$address' is from its config." ;;
                    *:Stopped|*:Paused) echo "# $guest_type '$guest', VLAN '$tag': no address is looked up, as its state is '$state'." ;;
                    *:-:*) echo "# $guest_type '$guest', VLAN '$tag': no address is looked up, as it has no guest agent." ;;
                    *)
                        address=$(guest_address "$guest" "$guest_type" "$card" || :)
                        echo "# $guest_type '$guest', VLAN '$tag': address looked up, found $(quoted "$address")." ;;
                esac
                [ "$name" != - ] || name=$none_text
                printf '%s\t%s %s %s\t%s\t%s\t%s\n' "$tag" "$guest_type" "$guest" "$name" "$state" "${address:--}" "$kind"
            } &
        done
        wait
    ) | sort -k 1,1n -k 3,3n
}

# Usage: last_guest_first ROWS. Prints the rows of guest_rows, with the guest whose config file changed last on top. Of equal times,
# that is the highest ID.
last_guest_first() {
    last_config='' last_guest=''
    for value in $(printf '%s\n' "$1" | awk -F '\t' '{ split($2, guest, " "); print guest[2] "/" guest[1] }' | sort -n); do
        guest=${value%/*}
        config=/etc/pve/lxc/$guest.conf
        [ "${value#*/}" = CT ] || config=/etc/pve/qemu-server/$guest.conf
        [ -n "$last_config" ] && [ -n "$(find "$last_config" -newer "$config" 2>/dev/null)" ] || last_config=$config last_guest=$guest
    done
    printf '%s\n' "$1" | awk -F '\t' -v last="$last_guest" '
        { split($2, guest, " ") }
        guest[2] == last && top == "" { top = $0; next }
        { rest = rest "\n" $0 }
        END { print top rest }'
}

# Asks if the container gets a VLAN, and which one. When guests on this bridge have one, it can be taken from a table of them. Without
# a terminal there is none, as nobody saw the choice.
ask_vlan() {
    answer=
    can_ask || { debug "No VLAN, as nobody can be asked. Only --vlan sets one then."; return 0; }
    [ -z "$back" ] || return 0
    # The lookups take a while, so after going back they only run again for another bridge.
    if [ "${guests_on-}" != "$bridge" ]; then
        busy_start 'Looking up the VLANs of other guests...'
        guests=$(guest_rows "$bridge")
        busy_stop
        found_in "$guests"
        guests=$found
        [ -z "$guests" ] || guests=$(last_guest_first "$guests")
        guests_on=$bridge
        if [ -n "$guests" ]; then
            debug "The config of '$(printf '%s\n' "$guests" | awk -F '\t' '{ print $2; exit }')' changed last, so its VLAN '${guests%%	*}' is the default."
        else
            debug "No container or VM on bridge '$bridge' has a VLAN, so no VLAN is the default."
        fi
    else
        debug "Same bridge as before, so the VLANs are not looked up again."
    fi
    save_as='vlan-use'
    if [ -n "$guests" ]; then ask_yes "Use a VLAN for the container?" y; else ask_yes "Use a VLAN for the container?" n; fi
    if [ "$answer" -eq 0 ]; then
        answer=
        [ -n "$back" ] || log "VLAN of the container: $none_text"
        return 0
    fi
    answer=other save_as=vlan
    if [ -n "$guests" ]; then
        table_rows 'VLAN|Used by|State|IP|Type' "$guests
Other	-	-	-	-"
        # The first row is the one that was used last. choose says in the log what was picked.
        choose_table "VLAN of the container" "${guests%%	*}" "$(row_values)" "$table_head"
    fi
    if [ "$answer" = other ]; then
        ask "VLAN tag from 1 to 4094" '' check_vlan
        [ -n "$back" ] || log "VLAN of the container: $answer"
    fi
}

# Asks if the container gets a MAC address of the user's choice, and which one. $answer is empty when Proxmox makes it.
ask_mac_address() {
    answer=
    can_ask || { debug "Proxmox makes the MAC address, as nobody can be asked. Only --mac-address sets one then."; return 0; }
    ask_yes "Set your own MAC address for the container? With no, Proxmox makes one" n
    if [ "$answer" -eq 0 ]; then
        answer=
        [ -n "$back" ] || log "MAC address of the container: Proxmox makes one"
        return 0
    fi
    ask "MAC address, such as 02:00:00:00:00:10" '' check_mac_address
    answer=$(mac_form "$answer")
    [ -n "$back" ] || log "MAC address of the container: $answer"
}

# Usage: ip_number ADDRESS. Prints an IPv4 address as one number.
ip_number() (
    IFS=.
    # shellcheck disable=SC2086 # Split at the dots.
    set -- $1
    echo "$((($1 << 24) + ($2 << 16) + ($3 << 8) + $4))"
)

# Sets the network of $ip, for in_network and gateway_misfit.
network_of_ip() {
    net_size=$((1 << (32 - ${ip#*/})))
    net_first=$(($(ip_number "${ip%/*}") / net_size * net_size))
}

# Usage: in_network ADDRESS. Is this an IPv4 address in the network that network_of_ip set?
in_network() {
    is_ipv4 "$1" && [ "$(($(ip_number "$1") / net_size * net_size))" -eq "$net_first" ]
}

# Usage: ip_text NUMBER. Prints the IPv4 address of a number.
ip_text() {
    echo "$(($1 >> 24)).$(($1 >> 16 & 255)).$(($1 >> 8 & 255)).$(($1 & 255))"
}

# Usage: gateway_misfit ADDRESS. Prints why this cannot be the gateway there, or nothing when it can. The first and last address of a
# network belong to no machine, except in a network of two.
gateway_misfit() {
    if ! in_network "$1"; then
        echo 'it is outside the network'
    elif [ "$1" = "${ip%/*}" ]; then
        echo 'it is the address of the new container'
    elif [ "$net_size" -gt 2 ]; then
        case $(ip_number "$1") in
            "$net_first"|$((net_first + net_size - 1))) echo 'it is the first or last address of the network' ;;
        esac
    fi
}

# Lists the containers on the same bridge and VLAN, by ID, each as ID ADDRESS GATEWAY. Without a fixed address and gateway in its
# config, such as with DHCP, a container that runs is looked up. ADDRESS and GATEWAY are - when that finds no gateway. It also prints
# lines for found_in.
guest_gateways() {
    for value in /etc/pve/lxc/*.conf; do
        [ -r "$value" ] || continue
        guest=${value##*/}
        # Snapshots and pending changes follow the first [section].
        awk -F '[ ,]+' -v id="${guest%.conf}" -v bridge="$bridge" -v tag="$vlan" -v none="$none_text" '
            function shown(text) { gsub(/[^A-Za-z0-9:._-]/, "", text); return text == "" ? none : "\047" text "\047" }
            /^\[/ { exit }
            /^net[0-9]+: / {
                cards++
                split("", card)
                for (i = 2; i <= NF; i++) { n = index($i, "="); card[substr($i, 1, n - 1)] = substr($i, n + 1) }
                sub(/\/.*/, "", card["ip"])
                note = "# Container \047" id "\047, card " shown(card["name"]) ": bridge " shown(card["bridge"]) ", VLAN " shown(card["tag"])
                if (card["bridge"] "" != bridge "") { print note ". Does not count: other bridge."; next }
                if (card["tag"] "" != tag "") { print note ". Does not count: other VLAN."; next }
                print note ", address " shown(card["ip"]) ", gateway " shown(card["gw"]) " in its config."
                if (card["ip"] ~ /^[0-9.]+$/ && card["gw"] != "") print id, card["ip"], card["gw"]
                else print id, "-", card["name"]
            }
            END { if (!cards) print "# Container \047" id "\047 does not count: it has no network card." }
        ' "$value" 2>/dev/null || :
    done | (
        # Side by side, as each lookup can take 2 seconds.
        while read -r guest address value; do
            case $guest:$address in
                '#:'*) printf '%s\n' "$guest $address $value"; continue ;;
                *:-) ;;
                *) echo "$guest $address $value"; continue ;;
            esac
            {
                read -r address value state <<EOF
$(container_network "$guest" "$value")
EOF
                # sort puts these below the line about its config.
                case $state in
                    off) echo "# Container '$guest', looked up: it is not running. Does not count." ;;
                    late) echo "# Container '$guest', looked up: no answer in 2 seconds. Does not count." ;;
                    *) echo "# Container '$guest', looked up: address '$address', gateway '$value' now." | sed "s/'-'/$none_text/g" ;;
                esac
                [ "$address" != - ] && [ "$value" != - ] || address=- value=-
                echo "$guest $address $value"
            } &
        done
        wait
    ) | sort -k 1,1n
}

# Prints the default gateway of this host if it fits and is reached over the bridge, or over a VLAN interface on it. It also prints
# lines for found_in.
host_gateway() {
    value=$(ip route show default 2>/dev/null | awk '
        {
            via = dev = ""
            for (i = 1; i < NF; i++) { if ($i == "via") via = $(i + 1); if ($i == "dev") dev = $(i + 1) }
            sub(/@.*/, "", dev)
            if (via != "" && dev != "") print via, dev
        }')
    [ -n "$value" ] || echo "# This host has no default gateway."
    printf '%s\n' "$value" | while read -r address value; do
        [ -n "$address" ] || continue
        misfit=$(gateway_misfit "$address")
        if [ -z "$misfit" ] && [ "$value" != "$bridge" ] && ! ip -o link show dev "$value" 2>/dev/null | grep -Fq "@$bridge: "; then
            misfit="'$value' is not bridge '$bridge' or a VLAN on it"
        fi
        if [ -n "$misfit" ]; then
            echo "# Gateway '$address' of this host, over '$value', does not count: $misfit."
            continue
        fi
        echo "# Gateway '$address' of this host, over '$value', fits."
        echo "$address"
        break
    done
}

# Looks for the gateway of the network of $ip. Sets $gateway_guess to it, or to nothing, $gateway_from to a line that says where it is
# from, and $gateway_known to 1 when it is in use already and not only a guess.
find_gateway() {
    gateway_guess='' gateway_from='' gateway_known=1
    network_of_ip
    debug "Looking for a gateway on bridge '$bridge', VLAN $(quoted "$vlan"). The network of '$ip' is '$(ip_text "$net_first")' to '$(ip_text $((net_first + net_size - 1)))'."
    # The lookups take a while, so after going back they only run again for another bridge or VLAN.
    if [ "${gateways_on-}" != "$bridge $vlan" ]; then
        busy_start 'Looking up the gateway of other containers...'
        gateways=$(guest_gateways)
        busy_stop
        found_in "$gateways"
        gateways=$found
        gateways_on="$bridge $vlan"
    else
        debug "Same bridge and VLAN as before, so the containers are not looked up again."
    fi
    # The most used one, with the first container that has it.
    found_in "$(printf '%s\n' "$gateways" | while read -r guest address value; do
        [ "${address:--}" != - ] || continue
        if ! in_network "$address"; then
            echo "# Container '$guest' does not count: its address '$address' is outside the network."
            continue
        fi
        misfit=$(gateway_misfit "$value")
        if [ -z "$misfit" ]; then echo "$guest $value"; else echo "# Gateway '$value' of container '$guest' does not count: $misfit."; fi
    done | awk '
        /^#/ { print; next }
        !($2 in id) { id[$2] = $1; list[++count] = $2 }
        { used[$2]++ }
        END {
            for (i = 1; i <= count; i++) {
                print "# Containers that use gateway \047" list[i] "\047: \047" used[list[i]] "\047."
                if (used[list[i]] > most) { most = used[list[i]]; best = list[i] }
            }
            if (count) print id[best], best
        }')"
    if [ -n "$found" ]; then
        gateway_guess=${found#* }
        gateway_from="Container '${found%% *}' uses gateway '$gateway_guess' in this network."
        debug "Chosen as the default gateway: '$gateway_guess', the one that most containers use."
        return 0
    fi
    debug "No container gives a gateway that counts, so the gateway of this host is next."
    found_in "$(host_gateway)"
    gateway_guess=$found
    if [ -n "$gateway_guess" ]; then
        gateway_from="The gateway of $this_host is '$gateway_guess', in this network."
        debug "Chosen as the default gateway: '$gateway_guess', the one of this host."
        return 0
    fi
    gateway_known=
    [ "$net_size" -gt 2 ] || { debug "No default gateway: the network is too small for a guess."; return 0; }
    value=$(ip_text $((net_first + 1)))
    misfit=$(gateway_misfit "$value")
    [ -z "$misfit" ] || { debug "No default gateway: the first address '$value' cannot be it, as $misfit."; return 0; }
    gateway_guess=$value
    debug "The first address '$value' is the default gateway, as a guess."
    gateway_from='No gateway is known for this network'
    case $gateways in *' - -'*) gateway_from='Could not read a gateway from the containers on this network' ;; esac
    gateway_from="$gateway_from, so the first address is the default. This is a guess."
}

# Usage: gateway_line QUESTION DEFAULT CHECK. The part of ask that reads the answer, with the line about the default above it. An
# earlier answer as the default gets no such line.
gateway_line() {
    [ -z "$gateway_from" ] || [ "$2" != "$gateway_guess" ] || log "$gateway_from"
    ask_line "$@"
}

# Asks for the gateway. Without a terminal it takes one that is in use already, but never a guess.
ask_gateway() {
    answer=
    [ -z "$back" ] || return 0
    # After going back, it only looks again for another network.
    if [ "${gateway_for-}" != "$bridge $vlan $ip" ]; then
        find_gateway
        gateway_for="$bridge $vlan $ip"
    else
        debug "Same bridge, VLAN and address as before, so the default gateway stays $(quoted "$gateway_guess")."
    fi
    if can_ask; then
        # An earlier answer only counts for the same network.
        ask_about=$gateway_for ask_with=gateway_line
        ask "Gateway address" "$gateway_guess" check_gateway
        ask_with=
    elif [ -n "$gateway_known" ]; then
        log "$gateway_from The new container uses it too."
        answer=$gateway_guess
    else
        fail "$(check_gateway '')${gateway_guess:+ For '$ip' it may be '$gateway_guess', but that is a guess.}"
    fi
}

# Warns about a gateway that was given or typed and does not fit the network. Some hosts need such a one, so it is no error.
gateway_warn() {
    network_of_ip
    misfit=$(gateway_misfit "$gateway")
    [ -z "$misfit" ] || warn "Gateway '$gateway' may not work for '$ip': $misfit."
}

# Usage: pick_default LIST PREFERRED. Prints PREFERRED if it is in LIST, or else the first entry.
pick_default() {
    if printf '%s\n' "$1" | grep -Fxq "$2"; then printf '%s\n' "$2"; else printf '%s\n' "$1" | head -n 1; fi
}

skipped() {
    case " $skip " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

# Usage: in_container COMMAND... Runs a command as root inside the container.
in_container() {
    # pct passes on this host's language settings, which a new container lacks. C.UTF-8 is always there.
    # It passes on the umask too. With 077, users in the container could not read the settings files the steps write.
    # And it passes on SUDO_USER, who is a user of this host. The steps would take that for a user in the container.
    # The steps have no terminal, so FEBKOSQ8_COLOR tells them that this one shows color. FEBKOSQ8_NO_SYSTEM_UPDATE is for common.sh.
    in_code=0
    no_update_set=
    [ "$no_system_update" -eq 0 ] || no_update_set=FEBKOSQ8_NO_SYSTEM_UPDATE=1
    (umask 022 && pct exec "$id" -- env -u LC_ALL -u LANGUAGE -u SUDO_USER LANG=C.UTF-8 ${color_off:+FEBKOSQ8_COLOR=1} \
        ${no_update_set:+"$no_update_set"} "$@" </dev/null) || in_code=$?
    # Without a state file, pct can hand Ctrl-C or Ctrl-\ to the command in the container only. Its exit code then says so.
    case $in_code in 130|131) exit "$in_code" ;; esac
    return "$in_code"
}

# The same as in_container, for a command that changes something. It is shown first.
run_in_container() {
    # The shell below keeps its own copy of these.
    line_before=RUN file_gap=
    (umask 022 && run pct exec "$id" -- env -u LC_ALL -u LANGUAGE -u SUDO_USER LANG=C.UTF-8 "$@" </dev/null)
}

# Usage: stage_start NAME [STEPS]. Ends the stage before it. STEPS is how many steps will run, for a stage that has steps.
stage_start() {
    stage_end
    stage_number=$((stage_number + 1))
    stage_name=$1
    stage_steps=${2:-}
    stage_at=0
    stage_t0=$(date +%s)
    stage_where
    stage_head="=== Stage $stage_number of $stage_count: $stage_name ==="
    status_start "Stage $stage_number of $stage_count: $stage_name" "$stage_t0"
    # On the screen too when only the state file gets the title.
    gap
    stage_say "$color_bold$stage_head$color_off   Total time: $(took "$state_t0")"
    [ "$stage_steps" != 0 ] || stage_say "$(log "This stage has nothing to run.")"
}

# Ends the stage that is running, if there is one, and keeps its time for the table.
stage_end() {
    [ -n "$stage_name" ] || return 0
    stage_time=$(took "$stage_t0")
    stage_table="$stage_table$(printf '  %-26s %s' "$stage_number $stage_name" "$stage_time")
"
    [ "$stage_steps" = 0 ] || gap
    [ "$stage_steps" = 0 ] || stage_say "$(success "Stage $stage_number of $stage_count: $stage_name ($stage_time) finished. Total time: $(took "$state_t0").")"
    stage_name=
}

# Usage: stage_step NAME [HOW]. Call it at the start of each step. It puts an empty line after the step before it.
stage_step() {
    # step_begin can have shown this step already. Then only the name comes back, as the copy before the step has its own.
    if [ "$step_begun" = "$1" ]; then
        step_begun=
        step_name "$1"
        stage_where "step $stage_at of $stage_steps: $step_shown"
        return 0
    fi
    [ "$stage_at" -eq 0 ] || gap
    step_name "$1"
    stage_at=$((stage_at + 1))
    stage_where "step $stage_at of $stage_steps: $step_shown"
    status_start "Stage $stage_number of $stage_count: $stage_name" "$stage_t0" "Step $stage_at of $stage_steps: $step_shown"
    stage_say "$(log "Step $stage_at of $stage_steps: $step_shown${2:-}. Total time: $(took "$state_t0").")"
}

# Usage: step_begin NAME [HOW]. The same as stage_step, but before root_step or user_step, for a copy that belongs to that step.
step_begin() {
    stage_step "$@"
    step_begun=$1
}

# Usage: stage_say TEXT. Shows where the run is. The status line shows that too, so with it TEXT only goes to the state file.
stage_say() {
    if ! status_size; then
        printf '%s\n' "$1"
        line_before='' file_gap=''
    elif [ -n "$state_file" ]; then
        # The lines before it are then in the state file already.
        state_flush
        state_add "$1"
    fi
}

# Usage: stage_where [STEP]. Sets where the run is, for its last line when it stops.
stage_where() {
    state_where="stage $stage_number of $stage_count ($stage_name)${1:+, $1}"
}

# Usage: count_kept STEP... Prints how many of these steps are not skipped.
count_kept() {
    kept=0
    for step in "$@"; do skipped "$step" || kept=$((kept + 1)); done
    echo "$kept"
}

# Usage: step_failed DIR. DIR is the folder in the container where the step keeps its state file.
step_failed() {
    debug "'$step_shown' ended with exit code '$in_code'. Looking for its state file in '$1' in the container."
    step_error="'$step_shown' failed after '$(took "$step_t0")'."
    # Only a file written since the step started is from this run. A step that failed in the download has none.
    step_file=$(in_container find "$1" -name "*_UTC-$step.log" -newermt "@$step_t0" 2>/dev/null | head -n 1)
    if [ -n "$step_file" ]; then
        step_error="$step_error Its state file in the container is '$step_file'."
    else
        step_error="$step_error It left no state file in the container."
    fi
    fail "$step_error"
}

# Runs when the setup stops after the container was made, also with Ctrl-C.
setup_stopped() {
    write_note stopped
    # Errors take another way to the screen, so this keeps the lines in order.
    state_flush
    block_start "$color_yellow" "Run this on $this_host to remove the unfinished container '$id'"
    # Without --force, Proxmox refuses to remove a running container.
    block_command "${todo_sudo}pct destroy $id --force"
    printf '%s\n' "The setup stopped, but the container is still there. This removes it with everything in it."
    block_end
}

# Usage: show_step USER SCRIPT ARGS... Shows how a step starts. The step itself shows the commands that it runs.
show_step() {
    step_user=$1 step_url=$base_url/$2
    shift 2
    say RUN "In container '$id', as '$step_user': $(command_text curl -fsSL "$step_url" -o '<temporaryFile>') && $(command_text sh '<temporaryFile>' "$@")"
}

# What the shell in the container does for a step: VERSIONS URL ARGS... It downloads the script, adds its name and version to the
# file VERSIONS for the note, and runs it. FEBKOSQ8_STEP turns off warn_alone of common.sh.
# shellcheck disable=SC2016 # The container's shell expands these.
step_run='f=$(mktemp) || exit 1
curl -fsSL "$2" -o "$f" || { rm -f "$f"; echo "Could not download $2" >&2; exit 1; }
{ printf "%s %s\n" "${2##*/}" "$(sed -n "s/^version=.\([0-9.]*\).\$/\1/p" "$f")" >>"$1"; } 2>/dev/null || :
trap : INT; shift 2; FEBKOSQ8_STEP=1 sh "$f" "$@"; rc=$?; rm -f "$f"; exit $rc'

# Usage: versions_read. Takes the versions that the steps left in the container, for the note, and removes those files. Fails if one stays.
versions_read() {
    # shellcheck disable=SC2016 # The container's shell expands these.
    step_versions=$(in_container sh -c 'rc=0; for f; do [ ! -f "$f" ] || cat "$f"; rm -f "$f" || rc=1; done; exit $rc' sh \
        "/root/$versions_name" "$user_home/$versions_name" 2>/dev/null)
}

# Usage: metadata_rows running|finished|stopped. Prints the rows of the note about this run, with each script that ran in the container.
metadata_rows() {
    note_row 'Main script' "$(script_link "proxmox/$state_script.sh") @$version"
    note_row 'Run started' "$(note_html "$made")"
    [ "$1" = running ] || note_row 'Setup took' "$(took "$state_t0")"
    for script in $steps_run; do
        note_row "$(script_link "$script")" "$(printf '%s\n' "$step_versions" | awk -v name="${script##*/}" '
            $1 == name && $2 ~ /^[0-9][0-9.]*$/ { found = "@" substr($2, 1, 20) }
            END { print (found == "" ? "unknown" : found) }')"
    done
    note_row 'Shared files' "$(printf '%s\n' "$shared_files" | tr , '\n' | while read -r shared_name shared_version; do
        printf '%s @%s\n' "$(script_link "shared/$shared_name")" "$(note_html "$shared_version")"
    done | paste -sd , - | sed 's/,/, /g')"
}

# Usage: script_link PATH. Prints the file name of a script as a link to it on GitHub, for the note. PATH is the one in scripts/setup.
script_link() {
    source_link "$repo/blob/main/scripts/setup/$1" "${1##*/}"
}

# Usage: root_step SCRIPT ARGS... Downloads a setup script inside the container and runs it as root.
root_step() {
    script=$1
    step=${script##*/}
    stage_step "${step%.sh}"
    step_t0=$(date +%s)
    shift
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    [ -z "$state_given_dir" ] || set -- "$@" --state-dir "$state_given_dir"
    [ "$state_off" -eq 0 ] || set -- "$@" --no-state-file
    show_step root "$script" "$@"
    steps_run="$steps_run $script"
    in_container sh -c "$step_run" sh "/root/$versions_name" "$base_url/$script" "$@" ||
        step_failed "${state_given_dir:-$root_state}"
    success "'$step_shown' finished in '$(took "$step_t0")'."
    steps_done="$steps_done $step"
}

# Usage: user_step SCRIPT ARGS... Runs a setup script inside the container as the new user.
user_step() {
    script=$1
    step=${script##*/}
    stage_step "${step%.sh}" " as $user"
    step_t0=$(date +%s)
    shift
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    [ "$state_off" -eq 0 ] || set -- "$@" --no-state-file
    # No --state-dir here, as root owns that folder. The user's steps use the user's default folder.
    user_state=$user_home/.local/state/febkosq8-utils-scripts
    # The step may call sudo with no one there to type a password, so allow it until the step ends.
    if [ "$passwordless" -eq 0 ]; then
        debug "'$user' needs a password for sudo, so a temporary rule lets this step use it without one."
        temp_sudo_added=1
        # shellcheck disable=SC2016 # The container's shell expands these.
        run_in_container sh -c 'printf "# fus: temporary sudo rule for %s\n# Managed by fus: %s\n%s ALL=(ALL:ALL) NOPASSWD: ALL\n" "$1" "$3" "$1" > "$2" && chmod 440 "$2"' \
            sh "$user" "$temp_sudo" "$repo @ v$version" ||
            fail "Could not let '$user' use sudo for '$step_shown'."
    fi
    show_step "$user" "$script" "$@"
    steps_run="$steps_run $script"
    # shellcheck disable=SC2016 # The container's shell expands these.
    in_container runuser -u "$user" -- env HOME="$user_home" USER="$user" LOGNAME="$user" SHELL=/bin/bash XDG_STATE_HOME="$user_home/.local/state" sh -c 'cd "$HOME" || exit 1
'"$step_run" sh "$user_home/$versions_name" "$base_url/$script" "$@" ||
        step_failed "$user_state"
    cleanup
    success "'$step_shown' finished in '$(took "$step_t0")'."
    steps_done="$steps_done $step"
}

# pacman 7 locks its downloads in with Landlock, and stops when the kernel does not have that on. A container uses the kernel of this
# host. This setting turns only that lock off, and it stays, as every later pacman in the container needs it too.
allow_pacman_downloads() {
    if grep -qsw landlock /sys/kernel/security/lsm; then
        debug "The kernel of this host has Landlock on, so pacman can lock its downloads in."
        return 0
    fi
    log "The kernel of this host does not have Landlock on, and pacman needs that to lock its downloads in. Turning that lock off in the container."
    # The template has the setting as a comment. Without that line, it goes below [options].
    # shellcheck disable=SC2016 # The container's shell expands these.
    run_in_container sh -c 'sed -i "s/^# *$2 *\$/$2/" "$1" && { grep -qx "$2" "$1" || sed -i "s/^\[options\].*/&\n$2/" "$1"; } && grep -qx "$2" "$1"' \
        sh /etc/pacman.conf DisableSandboxFilesystem ||
        fail "Could not change '/etc/pacman.conf' inside the container."
}

# Installs what the template of the system lacks and the setup scripts need: curl for every step, and an SSH server.
first_packages() {
    [ "$no_system_update" -eq 0 ] ||
        log "The system update is skipped, because of --no-system-update. Only the first packages, which the setup cannot do without, can still update what they need."
    case $system in
        ubuntu-*|debian-*)
            stage_step 'curl install'
            say RUN "In container '$id', as 'root', if curl is missing: apt-get update && apt-get -o DPkg::Lock::Timeout=120 install -y curl ca-certificates"
            # The first update of the container itself can use apt at this moment. "update" is tried again, as in full_update.
            # shellcheck disable=SC2016 # The container's shell expands these.
            in_container env DEBIAN_FRONTEND=noninteractive sh -c 'command -v curl >/dev/null 2>&1 && exit
tries=0
until apt-get update; do
    tries=$((tries + 1))
    [ "$tries" -lt 6 ] || exit 1
    sleep 20
done
apt-get -o DPkg::Lock::Timeout=120 install -y curl ca-certificates' ||
                fail "Could not install curl inside the container." ;;
        archlinux)
            stage_step 'first packages'
            allow_pacman_downloads
            # The template has no keys to check packages with. The newest keys come first, as the other packages can be signed with those.
            run_in_container sh -c 'pacman-key --init && pacman-key --populate archlinux && pacman -Sy --noconfirm --needed archlinux-keyring' ||
                fail "Could not set up the package keys inside the container."
            run_in_container pacman -Su --noconfirm --needed curl diffutils openssh || fail "Could not install the first packages inside the container."
            run_in_container systemctl enable --now sshd || fail "Could not start the SSH server inside the container." ;;
        *)
            stage_step 'first packages'
            # By its path, as the package curl cannot be installed next to curl-minimal.
            run_in_container dnf install -y /usr/bin/curl openssh-server tar || fail "Could not install the first packages inside the container."
            run_in_container systemctl enable --now sshd || fail "Could not start the SSH server inside the container." ;;
    esac
}

# Updates every package in the container. For apt it does what aup does. The others need no clean-up, as a new container has nothing old.
update_everything() {
    case $system in
        archlinux) run_in_container pacman -Syu --noconfirm; return ;;
        fedora-*|rockylinux-*) run_in_container dnf upgrade --refresh -y; return ;;
    esac
    debug "A failed update of the package list is tried up to '6' times. The other two parts are not tried again."
    say RUN "In container '$id', as 'root': apt-get -y -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold with update, then with full-upgrade, then with autoremove."
    # A timer in the container can use apt at this moment. The timeout does not cover the lock of "update", so that is tried again.
    # shellcheck disable=SC2016 # The container's shell expands these.
    in_container env DEBIAN_FRONTEND=noninteractive sh -c 'for part in update full-upgrade autoremove; do
    tries=0
    until apt-get -y -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$part"; do
        tries=$((tries + 1))
        [ "$part" = update ] && [ "$tries" -lt 6 ] || exit 1
        sleep 20
    done
done'
}

# The last install step, as the steps before it can add packages and sources.
full_update() {
    stage_step full-update
    step_t0=$(date +%s)
    update_code=0
    update_everything || update_code=$?
    if [ "$update_code" -eq 0 ]; then
        success "'$step_shown' finished in '$(took "$step_t0")'."
        steps_done="$steps_done $step"
        case $system in
            ubuntu-*) ;;
            *)
                # Only Ubuntu always makes this file when an update needs a restart. Nobody uses the container yet, so the others just get one.
                log "$(system_name) does not say if an update needs a restart, so the container restarts at the end."
                run_in_container touch /var/run/reboot-required || : ;;
        esac
    else
        # The setup itself is done, so this does not stop the run. The end says how to do it later.
        update_failed=1
        debug "The full update ended with exit code '$update_code' after '$(took "$step_t0")'. The setup goes on without it."
        warn "Could not update every package in container '$id'."
    fi
}

# Restarts the container to finish the updates, and waits until it answers and has network again. Nobody uses it yet.
restart_container() {
    restart_t0=$(date +%s)
    if run pct reboot "$id" </dev/null; then
        log "Waiting until container '$id' answers and has network again. This can take up to '2m 0s'."
        wait_t0=$(date +%s)
        # The file is gone after the restart, so this never takes the container from before it for the new one.
        until ! in_container test -f /var/run/reboot-required >/dev/null 2>&1 && in_container getent hosts github.com >/dev/null 2>&1; do
            [ $(($(date +%s) - wait_t0)) -lt 120 ] || { restart_failed=1; break; }
            sleep 2
        done
    else
        restart_failed=1
    fi
    if [ "$restart_failed" -eq 0 ]; then
        log "Container '$id' restarted in '$(took "$restart_t0")'."
        steps_done="$steps_done restart"
    else
        # The setup itself is done, so this does not stop the run. The end says how to do it by hand.
        warn "The restart of container '$id' did not work after '$(took "$restart_t0")'. Its state: '$(pct status "$id" 2>&1)'."
    fi
}

# The last step: the clean-up, the restart if the updates need one, and the to-do script if something is left for the user.
wrap_up() {
    stage_step wrap-up
    step_t0=$(date +%s)
    removed=
    cleanup
    # The note is written after this, so it uses the versions that are read here.
    if ! versions_read; then
        warn "Could not remove the list of script versions from container '$id'."
    elif [ -n "$step_versions" ]; then
        removed="$removed, the list of script versions"
    elif [ "$removed$temp_key_added$temp_gpg_added$temp_sudo_added" = 000 ]; then
        log "The setup left no temporary files in container '$id'."
    fi
    [ -z "$removed" ] || log "Removed from container '$id': ${removed#, }."

    if in_container test -f /var/run/reboot-required; then
        debug "The container has '/var/run/reboot-required', so it needs a restart."
        restart_container
    else
        debug "The container has no '/var/run/reboot-required'."
        log "Container '$id' needs no restart."
    fi

    if [ "$todo_count" -eq 0 ]; then
        debug "No to-do script, as nothing is left to do."
    elif [ "$state_off" -eq 1 ]; then
        debug "No to-do script, as --no-state-file keeps files off this host. The commands are shown instead."
    else
        show_write "$todo_file"
        if todo_write; then todo_made=1; else warn "Could not write '$todo_file'."; fi
        debug "Items of the to-do list: $(quoted "$todo_items"). The to-do script is there: '$todo_made', with 1 for yes."
    fi

    if [ "$restart_failed" -eq 0 ]; then
        success "'$step_shown' finished in '$(took "$step_t0")'."
    else
        log "'$step_shown' finished in '$(took "$step_t0")', but without the restart."
    fi
}

# Prints the README's command with every setting this run used, except the ID, a random host name, a fixed address and a
# chosen MAC address.
rerun_command() {
    # --defaults answers no to what is off here. What is on by default has a --no- option for that.
    set -- --defaults --user "$user"
    [ "$hostname" = "$default_hostname" ] || set -- "$@" --hostname "$hostname"
    set -- "$@" --system "$system" --template-storage "$template_storage" --storage "$storage" --disk "$disk" \
        --cores "$cores" --memory "$memory" --swap "$swap" --bridge "$bridge" ${vlan:+--vlan "$vlan"}
    # Two containers cannot share a fixed address or a MAC address, so the note says to add one.
    [ "$ip" != dhcp ] || set -- "$@" --ip dhcp
    set -- "$@" ${dns:+--dns "$dns"}
    [ "$privileged" -eq 0 ] || set -- "$@" --privileged
    if [ "$onboot" -eq 1 ]; then set -- "$@" --start-on-boot; else set -- "$@" --no-start-on-boot; fi
    case $key_file in
        '') ;;
        /*) set -- "$@" --add-file-public-ssh-keys "$key_file" ;;
        *) set -- "$@" --add-file-public-ssh-keys "$PWD/$key_file" ;;
    esac
    # Without its keys, the account only gives the Git name and email, so it is left out without Git.
    if [ -n "$github" ]; then
        set -- "$@" --github-user "$github" --add-github-user-public-ssh-keys
    elif [ -n "$github_user" ] && [ "$git" -eq 1 ]; then
        set -- "$@" --github-user "$github_user"
    fi
    set -- "$@" ${url:+--add-url-public-ssh-keys "$url"}
    [ "$add_febkosq8_ssh_keys" -eq 0 ] || set -- "$@" --add-febkosq8-public-ssh-keys
    while IFS= read -r key_path; do
        case $key_path in
            '') ;;
            /*) set -- "$@" --add-private-ssh-key "$key_path" ;;
            *) set -- "$@" --add-private-ssh-key "$PWD/$key_path" ;;
        esac
    done <<EOF
$private_keys
EOF
    if [ "$passwordless" -eq 1 ]; then set -- "$@" --passwordless-sudo; else set -- "$@" --no-passwordless-sudo; fi
    set -- "$@" ${timezone:+--timezone "$timezone"} ${ssh_port:+--ssh-port "$ssh_port"}
    [ "$allow_root" -eq 0 ] || set -- "$@" --ssh-allow-root-login
    [ "$allow_password" -eq 0 ] || set -- "$@" --ssh-allow-password-login
    # An empty value is the default of the script that runs in the container.
    set -- "$@" ${max_tries:+--ssh-max-login-tries "$max_tries"} ${block_forwarding:+--ssh-block-forwarding} ${allow_x11:+--ssh-allow-x11-forwarding}
    for value in $skip; do set -- "$@" --skip "$value"; done
    set -- "$@" ${open_ports:+--firewall-allow-ports "$open_ports"}
    for value in $interfaces; do set -- "$@" --firewall-interface "$value"; done
    set -- "$@" ${forward:+--firewall-forward-tailscale} ${ban_after:+--fail2ban-ban-after-failed-logins "$ban_after"} ${ban_time:+--fail2ban-ban-duration "$ban_time"}
    for value in $never_ban; do set -- "$@" --fail2ban-never-ban "$value"; done
    set -- "$@" ${never_ban_tailscale:+--fail2ban-never-ban-tailscale}
    # Another run looks up the address of its own host.
    [ "$never_ban_host_on" -eq 1 ] || skipped fail2ban || set -- "$@" --no-fail2ban-never-ban-host
    set -- "$@" ${reboot_at:+--auto-updates-reboot-at "$reboot_at"} ${reboot_after:+--auto-updates-reboot-after "$reboot_after"} ${no_reboot:+--auto-updates-no-reboot}
    [ "$tailscale" -eq 0 ] || set -- "$@" --tailscale ${routes:+--tailscale-routes "$routes"} ${exit_node:+--tailscale-exit-node} ${accept_routes:+--tailscale-accept-routes}
    [ "$docker" -eq 0 ] || set -- "$@" --docker
    case $docker$docker_no_sudo in 11) set -- "$@" --docker-without-sudo ;; 10) set -- "$@" --no-docker-without-sudo ;; esac
    [ "$node" -eq 0 ] || set -- "$@" --node
    set -- "$@" ${node_version:+--node-version "$node_version"}
    case $node$pnpm in 11) set -- "$@" --pnpm ;; 10) set -- "$@" --no-pnpm ;; esac
    [ "$pm2" -eq 0 ] || set -- "$@" --pm2
    [ "$cloudflared" -eq 0 ] || set -- "$@" --cloudflared
    [ "$vscode_tunnel" -eq 0 ] || set -- "$@" --vscode-tunnel
    if [ "$zsh" -eq 1 ]; then set -- "$@" --zsh; elif ! skipped shell-profile; then set -- "$@" --no-zsh; fi
    if [ "$git" -eq 1 ]; then set -- "$@" --git --git-name "$git_name" --git-email "$git_email"; else set -- "$@" --no-git; fi
    case $gpg_file in
        '') ;;
        /*) set -- "$@" --git-add-private-gpg-key "$gpg_file" ;;
        *) set -- "$@" --git-add-private-gpg-key "$PWD/$gpg_file" ;;
    esac
    case $git$github_ssh in 11) set -- "$@" --git-use-github-ssh ;; 10) set -- "$@" --no-git-use-github-ssh ;; esac
    [ "$no_system_update" -eq 0 ] || set -- "$@" --no-system-update
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    [ -z "$state_given_dir" ] || set -- "$@" --state-dir "$state_given_dir"
    [ "$state_off" -eq 0 ] || set -- "$@" --no-state-file
    # The Notes box fits about 68 characters, and one longer line makes the whole note wider than the box.
    # So the address is split too. Its next lines start at the left edge, as a space there would break it.
    printf 'curl -fsSL %s/\\\n%s/\\\nproxmox-container.sh | sh -s --' \
        "${base_url%%/febkosq8/*}" "febkosq8/${base_url#*/febkosq8/}"
    # An option goes on a new line when the line has 40 characters or more. The first option always does.
    note_width=40
    for value in "$@"; do
        value=$(shell_quote "$value")
        case $value in
            --*) [ "$note_width" -lt 40 ] || { printf ' \\\n '; note_width=0; } ;;
        esac
        printf ' %s' "$value"
        note_width=$((note_width + ${#value} + 1))
    done
    printf '\n'
}

# Usage: note_escape VALUE. Prints VALUE safe for HTML, but not between quotes.
note_escape() {
    printf '%s\n' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'
}

# Usage: note_html VALUE. Prints VALUE safe for HTML, and lets a long path wrap after a slash.
note_html() {
    note_escape "$1" | sed 's|/|/<wbr>|g'
}

# Usage: source_text ADDRESS TEXT [COUNT]. Prints where public SSH keys come from, for the summary.
source_text() {
    printf '%s%s\n' "$2" "${3:+ ($3)}"
}

# Usage: source_link ADDRESS TEXT [COUNT]. The same for the note, as a link when there is an ADDRESS.
source_link() {
    source_shown=$(note_html "$2")
    if [ -n "$1" ] && [ "$note_links" -eq 1 ]; then
        source_shown="<a href=\"$(note_escape "$1" | sed "s/\"/\\&quot;/g; s/'/\\&#39;/g")\">$source_shown</a>"
    fi
    printf '%s%s\n' "$source_shown" "${3:+ ($3)}"
}

# Usage: key_sources source_text|source_link. Prints where the public SSH keys come from, or $none_text, for the note as HTML.
key_sources() {
    no_source=$none_text
    [ "$1" = source_text ] || no_source=$(note_escape "$none_text")
    {
        [ -z "$key_file" ] || "$1" '' "$key_file"
        [ -z "$github" ] || "$1" "https://github.com/$github.keys" "github.com/$github" "$(printf '%s\n' "$github_keys" | grep -c .)"
        [ -z "$url" ] || "$1" "$url" "$url" "$(printf '%s\n' "$url_keys" | grep -c .)"
        [ "$add_febkosq8_ssh_keys" -eq 0 ] || "$1" "https://$febkosq8_keys" "$febkosq8_keys"
    } | awk -v none="$no_source" '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 } END { print NR ? "" : none }'
}

# Usage: note_list ' A B'. Prints "A, B", or $none_text. In the note, a list that can be empty also needs note_html.
note_list() {
    printf '%s\n' "$1" | sed "s/^ *//; s/ *\$//; s/  */, /g; s/^\$/$none_text/"
}

# Usage: note_row NAME HTML. Prints one table row.
note_row() {
    printf '<tr><td width="125">%s</td><td>%s</td></tr>\n' "$1" "$2"
}

# Usage: summary_row NAME VALUE. Prints one line of the summary.
summary_row() {
    printf '  %-16s %s\n' "$1" "$2"
}

# Usage: given_rows ROW. Runs ROW NAME VALUE for each of these settings that is in use.
given_rows() {
    [ -z "$dns" ] || "$1" 'DNS server' "$dns"
    [ -z "$max_tries" ] || "$1" 'Login tries' "$max_tries"
    [ -z "$block_forwarding" ] || "$1" 'SSH forwarding' blocked
    [ -z "$allow_x11" ] || "$1" 'X11 forwarding' yes
    [ -z "$open_ports" ] || "$1" 'Extra ports' "$(note_list "$(printf '%s\n' "$open_ports" | tr , ' ')")"
    [ -z "$interfaces" ] || "$1" 'SSH allowed on' "$(note_list "$interfaces")"
    [ -z "$forward" ] || "$1" 'Main network' 'open to Tailscale devices'
    [ -z "$ban_after" ] || "$1" 'Ban after' "$ban_after failed logins"
    [ -z "$ban_time" ] || "$1" 'Ban time' "$ban_time"
    never_banned="${never_ban_host:+, $(note_list "$never_ban_host") (this Proxmox host)}${never_ban:+, $(note_list "$never_ban")}${never_ban_tailscale:+, Tailscale devices}"
    [ -z "$never_banned" ] || "$1" 'Never banned' "${never_banned#, }"
    [ -z "$routes" ] || "$1" 'Shared networks' "$(note_list "$(printf '%s\n' "$routes" | tr , ' ')")"
    [ -z "$exit_node" ] || "$1" 'Exit node' yes
    [ -z "$accept_routes" ] || "$1" 'Accept routes' yes
    if [ "$no_system_update" -eq 1 ]; then
        update_text='skipped in this setup'
        skipped auto-updates || update_text="$update_text, but auto-updates installs updates every day"
        "$1" 'System update' "$update_text"
    fi
    # auto-updates.sh has the same 20 as its default.
    restart="${reboot_after:-20} minutes after the update, only when an update needs it"
    [ -z "$reboot_at" ] || restart="at $reboot_at, only when an update needs it"
    [ -z "$no_reboot" ] || restart=never
    skipped auto-updates || "$1" 'Update restart' "$restart"
    [ "$docker_no_sudo" -eq 0 ] || "$1" 'Docker no sudo' "$user"
    [ -z "$node_version" ] || "$1" 'Node.js version' "$node_version"
    [ "$github_ssh" -eq 0 ] || "$1" 'GitHub over SSH' yes
}

# Usage: note_fold TITLE. Prints what it reads as a folded part, with a line below it.
note_fold() {
    printf '\n<details><summary><b>%s</b></summary>\n\n' "$1"
    cat
    # The empty paragraphs give the same gap above and below the line.
    printf '\n</details>\n\n<p></p><hr><p></p>\n'
}

# Usage: note_text running|finished|stopped. Prints the container's note, in Markdown and HTML.
# Proxmox removes inline styles, but keeps tables, folds and the classes of its own icons and colors.
note_text() {
    note_status=
    case $1 in
        running) note_status='<i class="fa fa-clock-o warning"></i> Setup is running' ;;
        stopped) note_status="<i class=\"fa fa-times-circle critical\"></i> Setup stopped at $step_shown" ;;
    esac
    note_ssh="<code>ssh -p $note_port $user@$address</code>"
    if [ "$1" = running ] || [ -z "$address" ]; then
        note_ssh='not ready yet'
    elif [ "$1" = stopped ]; then
        note_ssh="$note_ssh (may not work yet)"
    elif [ "$ip" = dhcp ]; then
        note_ssh="$note_ssh (from DHCP, can change)"
    fi

    printf '<h4><i class="fa fa-cube"></i> %s</h4>\n\n' "$(note_html "$hostname")"
    [ -z "$note_status" ] || printf '<p>%s</p>\n\n' "$note_status"
    printf '<table width="100%%">\n'
    note_row SSH "$note_ssh"
    note_row 'Shell from the host' "<code>pct enter $id</code>"
    note_row System "$(system_name), user $user"
    printf '</table>\n\n<p></p>\n'
    {
        printf '<table width="100%%">\n'
        note_row 'Time zone' "$(note_html "${zone_shown:-unchanged}")"
        note_row 'Public SSH keys' "$(key_sources source_link)"
        note_row 'Private SSH keys' "$(note_html "$private_shown")"
        note_row Git "$(note_html "${git_as:-not set up}")"
        [ -z "$gpg_id" ] || note_row 'GPG key' "$(note_html "$gpg_shown")"
        note_row 'Root login' "$root_login"
        note_row 'Password login' "$password_login"
        given_rows note_row
        note_row Sudo "$( [ "$passwordless" -eq 1 ] && echo 'no password needed' || echo 'asks for a password')"
        note_row Privileged "$( [ "$privileged" -eq 1 ] && echo yes || echo no)"
        note_row 'Steps done' "$(note_html "$(note_list "$steps_done")")"
        note_row 'Steps skipped' "$(note_html "$(note_list "$skip")")"
        note_row Extras "$(note_html "$(note_list "$extras")")"
        printf '</table>\n'
    } | note_fold 'What was set up'
    {
        [ "$ip" = dhcp ] ||
            printf 'This container has a fixed address. Add <code>--ip</code> with a free one and <code>--gateway</code>, or the new one uses DHCP.\n\n'
        [ -z "$mac_address" ] ||
            printf 'This container has a MAC address of your choice. Add <code>--mac-address</code> with another one, or Proxmox makes one for the new container.\n\n'
        [ -z "$gpg_id" ] || [ -n "$gpg_file" ] ||
            printf 'The GPG key came from a keyring on this host, so the command leaves it out. Add <code>--git-add-private-gpg-key</code> with a key file.\n\n'
        [ -z "$key_off" ] ||
            printf 'You left out some SSH keys here. The command adds every key of its sources, so those too.\n\n'
        # shellcheck disable=SC2016 # The backticks are Markdown.
        printf '```sh\n%s\n```\n' "$(rerun_command)"
    } | note_fold 'Make another one like it'
    {
        printf '<table width="100%%">\n'
        metadata_rows "$1"
        printf '</table>\n'
    } | note_fold 'Script metadata'
    container_state="<samp>$(note_html "${state_given_dir:-$root_state}")</samp>${user_state:+<br><samp>$(note_html "$user_state")</samp>}"
    [ "$state_off" -eq 0 ] || container_state="<samp>$(note_html "$none_text")</samp>"
    {
        printf '<table width="100%%">\n'
        note_row 'On the host' "<samp>$(note_html "${state_file:-$none_text}")</samp>"
        note_row 'In the container' "$container_state"
        printf '</table>\n'
    } | note_fold 'Log files'
    # A div has no gap below it, so the closed note fits the box without scrolling.
    printf '\n<div>Made %s by <a href="%s">%s.sh</a> %s</div>\n' "$made" "$repo" "$state_script" "$version"
}

# Usage: write_note running|finished|stopped. Sets the note of the new container. A note that fails never stops the setup.
write_note() {
    note_links=1
    # The wrap-up can have read them already, and the files are gone then.
    [ -z "$steps_run" ] || { [ -n "$step_versions" ] || versions_read || :; debug "Versions of the scripts that ran in the container: $(quoted "$step_versions")."; }
    note=$(note_text "$1")
    # Proxmox allows 8192 characters and keeps the line breaks. A very long address fits only without its link.
    [ "${#note}" -le 8192 ] || { debug "The note has '${#note}' characters, and Proxmox allows '8192'. So its links are left out."; note_links=0; note=$(note_text "$1"); }
    debug "Note of the container: state '$1', '${#note}' characters."
    # The note is too long to show.
    say RUN "pct set $id --description '<textOfTheNote>'"
    pct set "$id" --description "$note" ||
        warn "Could not write the note of container '$id'."
}

# Usage: todo_add ITEM TEXT COMMAND. Adds something that only the user can do. TEXT says what the to-do script does for it, after
# "It will:". COMMAND does it without that script.
todo_add() {
    todo_count=$((todo_count + 1))
    todo_items="$todo_items${todo_items:+ }$1"
    todo_list="$todo_list  $todo_count. $2
"
    todo_commands="$todo_commands$todo_sudo$3
"
}

# Usage: root_only DIR. Checks that DIR and every folder above it belong to root, and that no one else can write to them.
root_only() {
    root_dir=$(cd -P -- "$1" 2>/dev/null && pwd -P) || return 1
    while [ "$root_dir" != / ]; do
        [ -n "$(find "$root_dir" -prune -user 0 ! -perm -020 ! -perm -002 2>/dev/null)" ] || return 1
        root_dir=$(dirname "$root_dir")
    done
}

# Sets $todo_file. Root runs that file, so it is never in a folder that another user can change.
todo_path() {
    todo_dir=$(state_root_dir)
    if [ -z "$state_given_dir" ]; then
        :
    elif root_only "$state_given_dir"; then
        todo_dir=$state_given_dir
    else
        debug "The to-do script does not go in '$state_given_dir', as others than root can change that folder."
    fi
    todo_file=$todo_dir/to-do-$id.sh
    debug "Place of the to-do script, if one is needed: '$todo_file'."
    todo_sudo=
    [ -z "${SUDO_USER:-}" ] || todo_sudo='sudo '
    todo_run="${todo_sudo}sh $(shell_quote "$todo_file")"
}

# Prints the to-do script. It has common.sh inside, so it needs nothing else and works offline. It has no password, key or sign-in
# link in it. It has only the lines of fus_tag, as a sync run never changes this script.
todo_script() {
    cat <<EOF
#!/bin/sh
$(fus_tag "to-do script for container $id")
# Does what is left to do for container $id. Run it as root on the Proxmox host. It removes itself when all is done.
# Made: $made, by $state_script.sh $version
set -u

id=$(shell_quote "$id")
hostname=$(shell_quote "$hostname")
items=$(shell_quote "$todo_items")
file=$(shell_quote "$todo_file")
again=$(shell_quote "$todo_run")
state_dir_wanted=$(shell_quote "$state_given_dir")
tailscale_routes=$(shell_quote "$routes")
tailscale_exit_node=${exit_node:-0}
tailscale_accept_routes=${accept_routes:-0}
tunnel_as=$(shell_quote "$tunnel_as")
tunnel_code=$(shell_quote "$user_home/.local/bin/code")
tunnel_name=$(shell_quote "$tunnel_name")

# For the part from common.sh.
state_script=to-do-$id
version=$version
repo=$repo
title=$(shell_quote "To-do list for container $id ($hostname)")
desc='Does what is left after the setup, such as a sign-in or a password.'
usage=to-do-$id.sh
shared_files=$(shell_quote "${shared_files%%,*}")
load_lines=
EOF
    cat <<'EOF'
load_t0=$(date +%s)
utc_time() {
    LC_ALL=C date -u '+%d-%b-%Y %H:%M:%S UTC'
}

EOF
    printf '%s\n' "$common_text"
    cat <<'EOF'

# Usage: ask_user TITLE TEXT. Says what to do right now.
ask_user() {
    block_start "$color_yellow" "$1"
    printf '%s\n' "$2"
    block_end
}

# Usage: item_text ITEM.
item_text() {
    case $1 in
        tailscale) echo 'Tailscale sign-in' ;;
        vscode-tunnel) echo 'VS Code Tunnel sign-in' ;;
        password:*) echo "Password of '${1#password:}'" ;;
    esac
}

do_tailscale() {
    show_read pct exec "$id" -- tailscale status
    if pct exec "$id" -- tailscale status </dev/null >/dev/null 2>&1; then
        log "Already signed in."
    else
        debug "Tailscale is not signed in yet, or does not answer."
        show_command pct exec "$id" -- tailscale up
        ask_user "Do this now: sign in to Tailscale" "Open the link below in your browser and sign in. After that, this goes on by itself."
        on_terminal pct exec "$id" -- tailscale up || return 1
    fi
    debug "Settings from the setup: routes to share $(quoted "$tailscale_routes"), exit node '$tailscale_exit_node', accept routes '$tailscale_accept_routes', with 1 for on."
    # Only now, as the first "tailscale up" puts every setting back to its default.
    run pct exec "$id" -- tailscale set --accept-dns=true </dev/null || return 1
    [ "$tailscale_accept_routes" -eq 0 ] || run pct exec "$id" -- tailscale set --accept-routes=true </dev/null || return 1
    [ -z "$tailscale_routes" ] || run pct exec "$id" -- tailscale set --advertise-routes="$tailscale_routes" </dev/null || return 1
    [ "$tailscale_exit_node" -eq 0 ] || run pct exec "$id" -- tailscale set --advertise-exit-node=true </dev/null || return 1
    [ -z "$tailscale_routes" ] && [ "$tailscale_exit_node" -eq 0 ] || approve=1
    run pct exec "$id" -- tailscale set --auto-update=true </dev/null || warn "Automatic updates are not available here. Continuing."
}

# The same two commands as in vscode-tunnel.sh. That script has the program and the systemd session ready.
do_vscode_tunnel() {
    # shellcheck disable=SC2086 # It is several words.
    set -- pct exec "$id" -- $tunnel_as
    show_read "$@" systemctl --user is-active --quiet code-tunnel.service
    if "$@" systemctl --user is-active --quiet code-tunnel.service </dev/null 2>/dev/null; then
        log "The tunnel already runs."
    else
        show_read "$@" "$tunnel_code" tunnel user show
        if "$@" "$tunnel_code" tunnel user show </dev/null >/dev/null 2>&1; then
            log "Already signed in."
        else
            show_command "$@" "$tunnel_code" tunnel user login
            ask_user "Do this now: sign in for the VS Code Tunnel" "Choose Microsoft or GitHub below. Then open the link in your browser and type the code. After that, this goes on by itself."
            on_terminal "$@" "$tunnel_code" tunnel user login || return 1
        fi
        show_command "$@" "$tunnel_code" tunnel service install --name "$tunnel_name"
        ask_user "Do this now: read Microsoft's licence" "Microsoft may ask below if you accept it. The tunnel starts only if you do."
        on_terminal "$@" "$tunnel_code" tunnel service install --name "$tunnel_name" || return 1
    fi
    log "Open the container in VS Code or a browser at: https://vscode.dev/tunnel/$tunnel_name"
}

# Usage: do_password USER.
do_password() {
    show_read pct exec "$id" -- passwd -S "$1"
    if pct exec "$id" -- passwd -S "$1" </dev/null 2>/dev/null | awk '$2 ~ /^PS?$/ { found = 1 } END { exit !found }'; then
        log "'$1' already has a password."
    else
        debug "'$1' has no password yet, or its state could not be read."
        show_command pct exec "$id" -- passwd "$1"
        ask_user "Do this now: choose a password for '$1'" "Type a new password for '$1' in container '$id', two times. You do not see it while you type."
        on_terminal pct exec "$id" -- passwd "$1"
    fi
}

# Usage: stop TEXT. For a problem before the first item.
stop() {
    fail "$1 Nothing was done."
}

if [ -n "$state_dir_wanted" ]; then state_start --state-dir "$state_dir_wanted"; else state_start; fi
[ "$(id -u)" -eq 0 ] || stop "Run this as root on the Proxmox host."
command -v pct >/dev/null 2>&1 || stop "There is no Proxmox on $this_machine."
config=$(pct config "$id" 2>/dev/null) || stop "There is no container '$id' on $this_host. If you removed it, you can delete '$file' too."
name=$(printf '%s\n' "$config" | sed -n 's/^hostname: //p' | head -n 1)
[ "$name" = "$hostname" ] || stop "Container '$id' is now called '$name', not '$hostname', so '$file' is not for it. You can delete that file."
log "This script runs on $this_host. Its 'pct exec' commands run inside container '$id' ('$hostname')."
debug "Container '$id' has the expected name '$hostname'. Items to do: $(quoted "$items")."
if [ "$(pct status "$id" 2>/dev/null)" != 'status: running' ]; then
    block_start "$color_yellow" "Run these lines one by one on $this_host to start container '$id' first"
    block_command "${again%%sh *}pct start $id
$again"
    printf '%s\n' "The container is not running, so nothing was done. The first line starts it, the second one runs this script again."
    block_end
    exit 1
fi

# Ctrl-C stops the item it is on, and then the next one starts.
trap : INT
count=0 at=0 left='' approve=0
for item in $items; do count=$((count + 1)); done
for item in $items; do
    at=$((at + 1)) item_code=0
    text=$(item_text "$item")
    gap
    printf '%s=== To do %s of %s: %s ===%s\n' "$color_bold" "$at" "$count" "$text" "$color_off"
    line_before='' file_gap=''
    log "Connecting to container '$id' ('$hostname')."
    case $item in
        tailscale) do_tailscale ;;
        vscode-tunnel) do_vscode_tunnel ;;
        password:*) do_password "${item#password:}" ;;
    esac || item_code=1
    log "Back on $this_host."
    if [ "$item_code" -eq 0 ]; then
        success "Done: $text."
    else
        warn "Not done: $text."
        left="$left${left:+, }$text"
    fi
done
if [ "$approve" -eq 1 ]; then
    block_start "$color_yellow" 'Open this in your browser to approve what the container shares'
    block_command 'https://login.tailscale.com/admin/machines'
    printf '%s\n' "This is the Tailscale admin console. The shared networks or the exit node of container '$id' work only after you approve them there."
    block_end
fi
if [ -n "$left" ]; then
    block_start "$color_yellow" "Run this on $this_host to finish what is left"
    block_command "$again"
    printf 'Still left: %s\n' "$left"
    block_end
    exit 1
fi
run rm -f "$file"
block_start "$color_green" "All is done for container '$id'"
printf '%s\n' "The to-do script is no longer needed, so it was removed from $this_host."
block_end
EOF
}

# Writes the to-do script to $todo_file, in the place of an old one. It gets that name only when it is complete.
todo_write() {
    (umask 077 && mkdir -p "$todo_dir") 2>/dev/null && [ ! -d "$todo_file" ] || return 1
    todo_new=$(mktemp "$todo_file.XXXXXX" 2>/dev/null) || return 1
    if todo_script >"$todo_new" && chmod 700 "$todo_new" && mv -f "$todo_new" "$todo_file"; then return 0; fi
    rm -f "$todo_new"
    return 1
}

# Fills the to-do list with what only the user can do.
todo_fill() {
    todo_count=0 todo_items='' todo_list='' todo_commands=''
    approve=
    [ -z "$routes$exit_node" ] || approve='. After that, you approve the shared networks or the exit node in its admin console'
    # The ranges have no character that a shell would change.
    [ "$tailscale" -eq 0 ] || todo_add tailscale "Sign you in to Tailscale. You get a link to open$approve" \
        "pct exec $id -- sh -c 'tailscale up && tailscale set --accept-dns=true${accept_routes:+ --accept-routes=true}${routes:+ --advertise-routes=$routes}${exit_node:+ --advertise-exit-node=true} && tailscale set --auto-update=true'"
    # Everything is given here, as pct passes on what root of this host has. The name is made as in vscode-tunnel.sh.
    tunnel_as="runuser -u $user -- env HOME=$user_home XDG_RUNTIME_DIR=/run/user/$user_id"
    tunnel_as="$tunnel_as DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$user_id/bus VSCODE_CLI_USE_FILE_KEYCHAIN=1"
    tunnel_name=$(printf '%.20s' "$hostname" | tr '[:upper:]' '[:lower:]')
    [ "$vscode_tunnel" -eq 0 ] || todo_add vscode-tunnel "Sign you in with GitHub or Microsoft for the VS Code Tunnel, and start it. You get a link to open" \
        "pct exec $id -- $tunnel_as sh -c '~/.local/bin/code tunnel user login && ~/.local/bin/code tunnel service install --name $tunnel_name'"
    needs=
    [ "$passwordless" -eq 1 ] || needs=sudo
    [ "$allow_password" -eq 0 ] || needs="${needs:+$needs and }password logins"
    [ -z "$needs" ] || todo_add "password:$user" "Ask you for a new password for '$user'. It is needed for '$needs'" "pct exec $id -- passwd $user"
    [ "$allow_root$allow_password" != 11 ] || todo_add password:root "Ask you for a new password for root. It is needed for root logins with a password" "pct exec $id -- passwd root"
}

# Shows the one line that does what is left, and then what it does. Without the to-do script, it shows a command for each item.
todo_show() {
    if [ "$todo_made" -eq 1 ]; then
        block_start "$color_yellow" "Run this on $this_host to finish the setup"
        block_command "$todo_run"
        printf 'It will:\n%s' "$todo_list"
    else
        block_start "$color_yellow" "Run these lines one by one on $this_host to finish the setup"
        block_command "${todo_commands%?}"
        printf 'They will:\n%s' "$todo_list"
    fi
    block_end
}

# Usage: left_inside PATH TEXT. Says how to remove a temporary PATH from the container when the script could not.
left_inside() {
    # Errors take another way to the screen, so this keeps the lines in order.
    state_flush
    block_start "$color_yellow" "Run this on $this_host to remove a temporary file from container '$id'"
    block_command "${todo_sudo}pct exec $id -- rm -rf $1"
    printf '%s\n' "The setup could not remove '$1' itself. $2"
    block_end
}

# Removes the temporary sudo rule and the copies of the private keys and the GPG key. If that fails, the next call tries again. The last one is on exit.
# Adds what it removed to $removed, for the wrap-up.
cleanup() {
    case $temp_key_added$temp_gpg_added$temp_sudo_added in
        000) debug "Clean-up: no temporary file is left in the container." ;;
        *) debug "Clean-up of the container: private SSH keys '$temp_key_added', GPG key '$temp_gpg_added', sudo rule '$temp_sudo_added', with 1 for one that is still there." ;;
    esac
    if [ "$temp_key_added" -eq 1 ]; then
        if run_in_container rm -rf "$temp_key_dir"; then
            temp_key_added=0 removed="$removed, '$temp_key_dir'"
        else
            left_inside "$temp_key_dir" 'It can have private SSH keys.'
        fi
    fi
    if [ "$temp_gpg_added" -eq 1 ]; then
        if run_in_container rm -rf "$temp_gpg_dir"; then
            temp_gpg_added=0 removed="$removed, '$temp_gpg_dir'"
        else
            left_inside "$temp_gpg_dir" 'It has the GPG key.'
        fi
    fi
    [ "$temp_sudo_added" -eq 1 ] || return 0
    if run_in_container rm -f "$temp_sudo"; then
        temp_sudo_added=0 removed="$removed, '$temp_sudo'"
    else
        left_inside "$temp_sudo" "It lets '$user' use sudo without a password."
    fi
}

main() {
    load_shared common.sh questions.sh keys.sh gpg.sh
    start_masked "$@"
    defaults=0
    id='' hostname='' system='' template_storage='' storage='' disk='' cores='' memory='' swap=''
    bridge='' vlan='' mac_address='' ip='' gateway='' privileged='' onboot=''
    user='' key_file='' file_keys='' github_user='' add_github=0 github='' github_keys='' github_notes='' url_from='' url='' url_keys='' url_notes='' add_febkosq8_ssh_keys='' febkosq8_notes='' key_off='' private_keys='' passwordless='' timezone='' ssh_port='' allow_root='' allow_password='' skip=''
    tailscale='' docker='' node='' pnpm='' pm2='' cloudflared='' vscode_tunnel='' zsh='' git='' git_name='' git_email='' profile_name='' profile_email='' github_email=''
    dns='' docker_no_sudo='' node_version='' github_ssh='' gpg_file='' gpg_id='' gpg_name='' gpg_dir='' gpg_stop='' gpg_copied='' user_default=''
    git_flag='' node_flag=''
    max_tries='' block_forwarding='' allow_x11='' open_ports='' interfaces='' forward='' ban_after='' ban_time='' never_ban=''
    routes='' exit_node='' accept_routes='' reboot_at='' reboot_after='' no_reboot='' never_ban_host='' never_ban_host_on=1 never_ban_tailscale='' turned_off=''
    # The given options that make no sense for a container that is already there.
    new_only='' setup_again=0 again=0
    while [ $# -gt 0 ]; do
        case $1 in
            --id|--user|--setup-again|--no-system-update|--defaults|--verbose|--state-dir|--no-state-file) ;;
            *) case ", $new_only," in *", $1,"*) ;; *) new_only="$new_only${new_only:+, }$1" ;; esac ;;
        esac
        case $1 in
            --id|--hostname|--system|--template-storage|--storage|--disk|--cores|--memory|--swap|--bridge|--vlan|--mac-address|--ip|--gateway|--dns|--github-user|--add-file-public-ssh-keys|--add-url-public-ssh-keys|--add-private-ssh-key|--user|--timezone|--ssh-port|--skip|--ssh-max-login-tries|--firewall-allow-ports|--firewall-interface|--fail2ban-never-ban|--fail2ban-ban-after-failed-logins|--fail2ban-ban-duration|--tailscale-routes|--auto-updates-reboot-at|--auto-updates-reboot-after|--node-version|--git-name|--git-email|--git-add-private-gpg-key)
                [ $# -ge 2 ] || fail "$1 needs a value."
                case $1 in
                    --id) id=$2 ;;
                    --hostname) hostname=$2 ;;
                    --system) system=$2 ;;
                    --template-storage) template_storage=$2 ;;
                    --storage) storage=$2 ;;
                    --disk) disk=$2 ;;
                    --cores) cores=$2 ;;
                    --memory) memory=$2 ;;
                    --swap) swap=$2 ;;
                    --bridge) bridge=$2 ;;
                    --vlan) vlan=$2 ;;
                    --mac-address) mac_address=$2 ;;
                    --ip) ip=$2 ;;
                    --gateway) gateway=$2 ;;
                    --add-file-public-ssh-keys) key_file=$2 ;;
                    --dns) dns=$2 ;;
                    --github-user) github_user=$2 ;;
                    --ssh-max-login-tries) max_tries=$2 ;;
                    --firewall-allow-ports) open_ports=$2 ;;
                    --firewall-interface) interfaces="$interfaces $2" ;;
                    --fail2ban-never-ban) never_ban="$never_ban $2" ;;
                    --fail2ban-ban-after-failed-logins) ban_after=$2 ;;
                    --fail2ban-ban-duration) ban_time=$2 ;;
                    --tailscale-routes) routes=$2 ;;
                    --auto-updates-reboot-at) reboot_at=$2 ;;
                    --auto-updates-reboot-after) reboot_after=$2 ;;
                    --node-version) node_version=$2 ;;
                    --add-url-public-ssh-keys) url_from=$2 ;;
                    --add-private-ssh-key) private_keys="$private_keys${private_keys:+
}$2" ;;
                    --user) user=$2 ;;
                    --timezone) timezone=$2 ;;
                    --ssh-port) ssh_port=$2 ;;
                    --skip) skip="$skip $2" ;;
                    --git-name) git_name=$2 git=1 git_flag=${git_flag:-$1} ;;
                    --git-email) git_email=$2 git=1 git_flag=${git_flag:-$1} ;;
                    --git-add-private-gpg-key) gpg_file=$2 git=1 git_flag=${git_flag:-$1} ;;
                esac
                shift 2 ;;
            --add-private-ssh-key=*|--git-add-private-gpg-key=*) fail "Put a space, not =, between ${1%%=*} and the file." ;;
            --ssh-allow-root-login) allow_root=1; shift ;;
            --ssh-allow-password-login) allow_password=1; shift ;;
            --ssh-block-forwarding) block_forwarding=1; shift ;;
            --ssh-allow-x11-forwarding) allow_x11=1; shift ;;
            --firewall-forward-tailscale) forward=1; shift ;;
            --auto-updates-no-reboot) no_reboot=1; shift ;;
            --tailscale-exit-node) exit_node=1; shift ;;
            --tailscale-accept-routes) accept_routes=1; shift ;;
            --privileged) privileged=1; shift ;;
            --start-on-boot) onboot=1; shift ;;
            --no-start-on-boot) onboot=0; shift ;;
            --add-github-user-public-ssh-keys) add_github=1; shift ;;
            --add-febkosq8-public-ssh-keys) add_febkosq8_ssh_keys=1; shift ;;
            --passwordless-sudo) passwordless=1; shift ;;
            --tailscale) tailscale=1; shift ;;
            --docker) docker=1; shift ;;
            --docker-without-sudo) docker_no_sudo=1; shift ;;
            --git-use-github-ssh) github_ssh=1; shift ;;
            --node) node=1 node_flag=${node_flag:-$1}; shift ;;
            --pnpm) pnpm=1 node=1 node_flag=${node_flag:-$1}; shift ;;
            --pm2) pm2=1 node=1 node_flag=${node_flag:-$1}; shift ;;
            --cloudflared) cloudflared=1; shift ;;
            --vscode-tunnel) vscode_tunnel=1; shift ;;
            --git) git=1 git_flag=${git_flag:-$1}; shift ;;
            --zsh) zsh=1; shift ;;
            --no-passwordless-sudo|--no-docker-without-sudo|--no-pnpm|--no-zsh|--no-git|--no-git-use-github-ssh) turned_off="$turned_off $1"; shift ;;
            --no-fail2ban-never-ban-host) never_ban_host_on=0; shift ;;
            --fail2ban-never-ban-tailscale) never_ban_tailscale=1; shift ;;
            --setup-again) setup_again=1; shift ;;
            --no-system-update) no_system_update=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *)
                # The unknown option can then be a line of the key.
                [ "$mask_on" -eq 0 ] || fail "The value of --add-private-ssh-key or --git-add-private-gpg-key is not a file."
                state_flush; usage >&2; fail "Unknown option: '$1'" ;;
        esac
    done

    state_left='Nothing was created.' stage_count=7 existing=0
    # An ID that is taken needs no templates, storages or bridges, and a problem with those must not stop the run.
    if [ "$setup_again" -eq 1 ] || guest_find "$id"; then
        state_left='Nothing was changed.' stage_count=2 existing=1
    fi
    step_begun='' stage_number=0 stage_name='' stage_table='' state_hook=run_ended
    stage_start Checks
    machine_start
    machine_root "on the Proxmox host. Inside a container, VM or other machine, run setup-machine.sh instead"
    if [ "$machine_ok" -eq 1 ]; then
        machine_check "is this a Proxmox host"
        missing=
        for tool in pct pveam pvesm pvesh; do
            command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
        done
        if [ -z "$missing" ]; then
            machine_passed "this is a Proxmox host, with pct, pveam, pvesm and pvesh."
        else
            machine_failed "missing '${missing# }'. This script must run on the Proxmox host. Inside a container, VM or other machine, run setup-machine.sh instead."
        fi
    fi
    # The other checks need these tools.
    if [ "$machine_ok" -eq 1 ] && [ "$existing" -eq 0 ]; then
        machine_check "which systems does Proxmox have a template for"
        show_command pveam update
        busy_start 'Updating the list of templates...'
        pveam update >/dev/null 2>&1 || { busy_stop; warn "Could not update the template list. Using the list from before."; }
        busy_start 'Reading the list of templates...'
        available=$(templates_known)
        busy_stop
        show_read pveam available --section system
        systems=$(systems_list)
        # So it is in no list, and it is not the default or a saved answer. check_system has the error for --system.
        if [ "$no_system_update" -eq 1 ] && in_list "$systems" archlinux; then
            systems=$(printf '%s\n' "$systems" | sed '/^archlinux$/d')
            [ -n "$system" ] || log "Arch Linux is not offered, as a new container of it needs a full update, and --no-system-update is on."
        fi
        debug "Templates that Proxmox can download, for the systems that the setup scripts know: $(quoted "$available")."
        if [ -n "$systems" ]; then
            machine_passed "systems with a template: $(one_line "$systems")."
        else
            machine_failed "Proxmox lists no template of a system that this script knows. Check that this host can reach the internet."
        fi
        machine_check "which storages can hold templates"
        busy_start 'Looking at the storages...'
        template_rows=$(storages vztmpl)
        busy_stop
        show_read pvesm status --content vztmpl
        found_in "$template_rows"
        template_rows=$found
        template_storages=$(printf '%s\n' "$template_rows" | cut -f 1)
        if [ -n "$template_storages" ]; then
            machine_passed "storages for templates: $(one_line "$template_storages")."
        else
            machine_failed "no active storage can hold container templates."
        fi
        machine_check "which storages can hold container disks"
        busy_start 'Looking at the storages...'
        disk_rows=$(storages rootdir)
        busy_stop
        show_read pvesm status --content rootdir
        found_in "$disk_rows"
        disk_rows=$found
        disk_storages=$(printf '%s\n' "$disk_rows" | cut -f 1)
        if [ -n "$disk_storages" ]; then
            machine_passed "storages for container disks: $(one_line "$disk_storages")."
        else
            machine_failed "no active storage can hold container disks."
        fi
        machine_check "which network bridges are there"
        bridges=$(bridges_list)
        show_read ip -o link show type bridge
        debug "Bridges with a name that starts with 'fwbr' are left out, as Proxmox makes those for its firewall."
        if [ -n "$bridges" ]; then
            machine_passed "network bridges: $(one_line "$bridges")."
        else
            machine_failed "this host has no network bridge."
        fi
    fi
    machine_end
    if [ "$existing" -eq 1 ]; then
        [ -n "$id" ] || can_ask || fail "--setup-again needs the ID of the container. The option is --id <containerId>."
        check_given check_id "$id"
        [ -n "$id" ] || { ask "Container ID" '' check_id; id=$answer; }
        again_ask
        [ "$again" -eq 1 ] || { state_no=1; exit 1; }
        set_up_again
        return 0
    fi
    # The ID of --id was free before the checks above. check_id takes a container that is there, so it would not stop this.
    ! guest_find "$id" || fail "ID '$id' was taken in the meantime. Nothing was created."

    # A long-term version has an even year and .04.
    lts_systems=$(printf '%s\n' "$systems" | awk -F '[-.]' '$1 == "ubuntu" && $2 % 2 == 0 && $3 == "04"')
    default_system=$(printf '%s\n' "${lts_systems:-$systems}" | head -n 1)
    # A new random host name each run, such as ubuntu-k3f9x2ab. The name of the system goes in front once that is known.
    # Reads exactly 8 bytes: an endless tr </dev/urandom | head pipe can hang when SIGPIPE is ignored.
    random_name=$(od -An -N8 -tu1 /dev/urandom | awk '{ for (i = 1; i <= NF; i++) printf "%s", substr("abcdefghijklmnopqrstuvwxyz0123456789", $i % 36 + 1, 1) }')
    host_timezone=$(timedatectl show --property=Timezone --value 2>/dev/null || true)
    debug "Long-term versions of Ubuntu, with an even year and .04: $(quoted "$lts_systems")."
    debug "Random part of the host name in this run: '$random_name'."
    debug "Time zone of this host, the default for the container: $(quoted "$host_timezone")."
    host_ssh_read

    # The options, before any question.
    for value in $turned_off; do
        turned_on_by=--${value#--no-}
        case $value in
            # Other options turn Git on too.
            --no-git) turned_on=$git turned_on_by=$git_flag git=0 git_flag=$value ;;
            --no-passwordless-sudo) turned_on=$passwordless passwordless=0 ;;
            --no-docker-without-sudo) turned_on=$docker_no_sudo docker_no_sudo=0 ;;
            --no-pnpm) turned_on=$pnpm pnpm=0 ;;
            --no-zsh) turned_on=$zsh zsh=0 ;;
            --no-git-use-github-ssh) turned_on=$github_ssh github_ssh=0 ;;
        esac
        [ "$turned_on" != 1 ] || fail "$turned_on_by and $value cannot be used together. Choose one."
    done
    check_given check_id "$id"
    check_given check_hostname "$hostname"
    check_given check_system "$system"
    check_given check_template_storage "$template_storage"
    check_given check_storage "$storage"
    check_given check_disk "$disk"
    check_given check_cores "$cores"
    check_given check_memory "$memory"
    check_given check_swap "$swap"
    check_given check_bridge "$bridge"
    check_given check_vlan "$vlan"
    check_given check_mac_address "$mac_address"
    mac_address=$(mac_form "$mac_address")
    check_given check_ip "$ip"
    ip_with_bits "$ip"; ip=$answer
    check_given check_gateway "$gateway"
    check_given check_new_user "$user"
    check_given check_skip "${skip# }"
    check_given check_key_file "$key_file"
    private_keys_check "$private_keys"
    [ -z "$problem" ] || fail "$problem"
    [ -z "$gpg_file" ] || gpg_take "$gpg_file"
    [ -z "$problem" ] || fail "$problem"
    check_given check_timezone "$timezone"
    check_given check_ssh_port "$ssh_port"
    check_given check_git_email "$git_email"
    check_given check_dns "$dns"
    check_given check_ports "$open_ports"
    check_given check_addresses "${never_ban# }"
    check_given check_tries "$max_tries"
    [ "$block_forwarding$allow_x11" != 11 ] ||
        fail "--ssh-block-forwarding also blocks X11 forwarding, so it cannot be used with --ssh-allow-x11-forwarding. Leave one of them out."
    check_given check_interfaces "${interfaces# }"
    check_given check_failed_logins "$ban_after"
    check_given check_duration "$ban_time"
    check_given check_routes "$routes"
    check_given check_time "$reboot_at"
    check_given check_minutes "$reboot_after"
    case ${reboot_at:+x}${reboot_after:+x}${no_reboot:+x} in
        xx*) fail "--auto-updates-reboot-at, --auto-updates-reboot-after and --auto-updates-no-reboot cannot be used together. Use only one of them." ;;
    esac
    check_given check_version "$node_version"
    check_given check_github "$github_user"
    github_user=$(github_name "$github_user")
    if [ "$add_github" -eq 1 ] && [ -n "$github_user" ]; then
        github_fetch "$github_user"
        [ -z "$problem" ] || fail "$problem"
    elif [ "$add_github" -eq 1 ] && ! can_ask; then
        fail "--add-github-user-public-ssh-keys needs an account. The option is --github-user <githubNameOrUrl>."
    fi
    if [ -n "$url_from" ]; then
        url_fetch "$url_from"
        [ -z "$problem" ] || fail "$problem"
    fi
    if [ -n "$add_febkosq8_ssh_keys" ]; then
        febkosq8_fetch
        [ -z "$problem" ] || fail "$problem"
    fi
    file_fetch
    debug "All values that came from options are valid."

    stage_start Questions
    can_ask || log "There is nothing to ask in this run."
    back_hook=gpg_drop
    save_read
    # After going back, the questions start again with these as they are now, so that nothing of a dropped answer stays. Every
    # variable that ask_questions changes and that has a value before it must be here.
    back_run ask_questions 'id again system hostname template_storage storage disk cores memory swap bridge vlan mac_address ip gateway privileged onboot
        github_user profile_name profile_email github_email user_default user skip git tailscale docker node cloudflared vscode_tunnel
        key_file file_keys github github_keys github_notes url url_keys url_notes add_febkosq8_ssh_keys febkosq8_notes key_off private_keys gpg_file gpg_id gpg_name passwordless timezone
        never_ban_host never_ban_host_on never_ban_tailscale never_ban ssh_port allow_root allow_password max_tries block_forwarding allow_x11
        open_ports interfaces forward ban_after ban_time routes exit_node accept_routes docker_no_sudo node_version pnpm pm2
        git_name git_email github_ssh zsh no_reboot reboot_after reboot_at'
    if [ "$again" -eq 1 ]; then set_up_again; else create_container; fi
}

# Asks if the container that has the ID $id already is set up again. Sets $again to 1 for yes.
again_ask() {
    guest_find "$id" && [ "$guest_is" = container ] || fail "Container '$id' is no longer on $this_host. Nothing was changed."
    if [ "$setup_again" -eq 1 ]; then
        again=1
        log "Container '$id' ('$guest_name') already exists. It is set up again because of --setup-again."
    else
        ask_yes "Container '$id' ('$guest_name') already exists. Set it up again?" n
        again=$answer
    fi
}

# What the shell in the container does to set it up again: URL ARGS... Unlike $step_run it sets no FEBKOSQ8_STEP, as people can be
# logged in to this container, and then the warnings of the scripts matter.
# shellcheck disable=SC2016 # The container's shell expands these.
again_run='f=$(mktemp) || exit 1
curl -fsSL "$1" -o "$f" || { rm -f "$f"; echo "Could not download $1" >&2; exit 1; }
trap : INT; shift; sh "$f" "$@"; rc=$?; rm -f "$f"; exit $rc'

# Usage: again_exec COMMAND... The same as in_container, but the command keeps the terminal, so it can ask questions.
again_exec() {
    (umask 022 && pct exec "$id" -- env -u LC_ALL -u LANGUAGE -u SUDO_USER LANG=C.UTF-8 "$@")
}

# Runs setup-machine.sh inside the container $id, which was there before this run. Never put anything here that changes the container
# itself, and never call create_container or its exit trap for it, as that offers to remove the container.
set_up_again() {
    state_left='Nothing was changed.' stage_count=$((stage_number + 1))
    stage_start 'Set up again'
    todo_path
    show_read pct status "$id"
    again_state=$(pct status "$id" 2>/dev/null </dev/null) || :
    again_state=${again_state#status: }
    log "Container '$id' ('$guest_name'): system '${guest_system:-unknown}', state '${again_state:-unknown}'."
    case $again_state in
        running) ;;
        stopped)
            if ! can_ask; then
                state_flush
                block_start "$color_yellow" "Run this on $this_host to start container '$id' first"
                block_command "${todo_sudo}pct start $id"
                printf '%s\n' "The container is stopped, and this run cannot ask if it may start it. After that, run this script again."
                block_end
                fail "Container '$id' ('$guest_name') is stopped. $state_left"
            fi
            ask_yes "Container '$id' ('$guest_name') is stopped. Start it now?" n
            [ "$answer" -eq 1 ] || { state_no=1; exit 1; }
            state_left="Container '$id' was started. Nothing else was changed."
            run pct start "$id" </dev/null || fail "Container '$id' did not start."
            log "Waiting until container '$id' answers and has network. This can take up to '2m 0s'."
            wait_t0=$(date +%s)
            until in_container getent hosts github.com >/dev/null 2>&1; do
                [ $(($(date +%s) - wait_t0)) -lt 120 ] || fail "Container '$id' has no working network or DNS. $state_left"
                sleep 2
            done ;;
        *) fail "Could not read if container '$id' runs. $state_left" ;;
    esac
    in_container sh -c 'command -v curl' >/dev/null 2>&1 ||
        fail "Container '$id' has no curl, or does not answer. Install curl in it, then run this script again. $state_left"
    [ ! -e "$todo_file" ] || log "The to-do script '$todo_file' belongs to the first setup of the container. This run does not use or change it."

    set --
    [ -z "$user" ] || set -- "$@" --user "$user"
    [ "$no_system_update" -eq 0 ] || set -- "$@" --no-system-update
    [ "$defaults" -eq 0 ] || set -- "$@" --defaults
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    [ -z "$state_given_dir" ] || set -- "$@" --state-dir "$state_given_dir"
    [ "$state_off" -eq 0 ] || set -- "$@" --no-state-file
    log "Connecting to container '$id' ('$guest_name')."
    show_step root setup-machine.sh "$@"
    state_left="Container '$id' keeps what was done in it so far."
    # The script in the container has a status line of its own.
    status_stop
    again_code=0
    if can_ask; then
        debug "The script in the container has the terminal, so its output is only in its own state file."
        on_terminal again_exec sh -c "$again_run" sh "$base_url/setup-machine.sh" "$@" || again_code=$?
    else
        in_container sh -c "$again_run" sh "$base_url/setup-machine.sh" "$@" || again_code=$?
    fi
    log "Back on $this_host."
    if [ "$state_off" -eq 0 ]; then
        again_state_dir=${state_given_dir:-$root_state}
        again_read="cat \"\$(ls -t $(shell_quote "$again_state_dir")/*_UTC-setup-machine.log | head -n 1)\""
        log "State files of the setup, inside the container: $again_state_dir. To read the newest one of setup-machine, run on $this_host: ${todo_sudo}$(command_text pct exec "$id" -- sh -c "$again_read")"
    fi
    if [ "$again_code" -ne 0 ]; then
        # state_end has its own words for a run that was stopped.
        case $again_code in
            129|130|131|143) ;;
            *) error "The setup in container '$id' ('$guest_name') ended with exit code '$again_code'. The lines above say why." ;;
        esac
        exit "$again_code"
    fi
    stage_end
    success "Container '$id' ('$guest_name') is set up again."
}

# Asks for all that no option gave, shows the summary and asks if it is right. back_run runs it again after a $, so it then
# returns before it does slow work or prints something itself.
ask_questions() {
    [ -z "$save_lines" ] || save_offer
    [ -z "$back" ] || return 0

    # Container questions. The ones without a save_as are not saved for the next run: those that fit only this container, that give
    # away power, or that are about keys.
    if [ -z "$id" ] && [ -z "${next_id+set}" ]; then
        busy_start 'Looking for a free container ID...'
        # When it fails, it runs again to show why. An error would be drawn into the spinner.
        next_id=$(pvesh get /cluster/nextid 2>/dev/null) || { busy_stop; next_id=$(pvesh get /cluster/nextid) || :; }
        busy_stop
        show_read pvesh get /cluster/nextid
        debug "Next free container ID of Proxmox, the default: $(quoted "$next_id")."
    fi
    while ! given "Container ID" --id "$id"; do
        ask "Container ID" "$next_id" check_id
        [ -z "$back" ] || return 0
        id=$answer
        guest_find "$id" || break
        # After a no, the ID is asked again.
        again_ask
        [ "$back$again" = 0 ] || return 0
        id=
    done
    if [ -z "$system" ] || [ -z "$template_storage" ] && [ -z "${downloaded+set}" ]; then
        busy_start 'Looking for downloaded templates...'
        downloaded=$(templates_list)
        busy_stop
        found_in "$downloaded"
        downloaded=$found
        debug "Downloaded templates, each behind its storage: $(quoted "$downloaded")."
    fi
    given "System of the container" --system "$system" || { choose_system; system=$answer; }
    default_hostname=${system%%-*}-$random_name
    given "Host name" --hostname "$hostname" || { ask "Host name" "$default_hostname" check_hostname; hostname=$answer; }
    # A storage that has the template already is used without a question, so nothing is downloaded twice.
    if ! given "Storage for the template" --template-storage "$template_storage"; then
        value=$(storages_with "$system")
        template_storage=$(pick_default "${value:-$template_storages}" local)
        debug "Template '$(template_of "$system")' is on these storages: $(quoted "$value")."
        debug "Default storage for the template: '$template_storage'. 'local' goes first, then the first of the list."
        if [ -z "$value" ]; then
            save_as='template-storage'
            choose_storage "Storage to download the template to" "$template_storage" "$template_rows"; template_storage=$answer
        elif can_ask; then
            log "The template is already downloaded on '$template_storage'."
        fi
    fi
    given "Storage for the disk" --storage "$storage" || {
        value=$(most_free "$disk_rows")
        debug "Default storage for the disk: '$value'. It has the most free space, or it is 'local-lvm' or the first of equal ones."
        save_as=storage
        choose_storage "Storage for the disk of the container" "$value" "$disk_rows"; storage=$answer
    }
    given "Disk size in GB" --disk "$disk" || { save_as=disk; ask "Disk size in GB" 15 check_disk; disk=$answer; }
    given "CPU cores" --cores "$cores" || { save_as=cores; ask "CPU cores" 2 check_cores; cores=$answer; }
    given "Memory in MB" --memory "$memory" || { save_as=memory; ask_size "Memory of the container in MB" 2048 check_memory; memory=$answer; }
    given "Swap in MB" --swap "$swap" || { save_as=swap; ask_size "Swap of the container in MB. 0 for none" 1024 check_swap; swap=$answer; }
    given "Network bridge" --bridge "$bridge" || {
        busy_start 'Looking at the network bridges...'; table_rows 'Bridge|Address|Used by' "$(bridge_rows)"; busy_stop
        value=$(pick_default "$bridges" vmbr0)
        debug "Default bridge: '$value'. 'vmbr0' goes first, then the first of the list."
        save_as=bridge
        choose_table "Network bridge that connects the container" "$value" "$table_body" "$table_head"; bridge=$answer
    }
    given "VLAN" --vlan "$vlan" || { ask_vlan; vlan=$answer; }
    given "MAC address" --mac-address "$mac_address" || { ask_mac_address; mac_address=$answer; }
    [ -z "$mac_address" ] || debug "MAC address '$mac_address' is in the form that Proxmox stores. No other container or VM in '/etc/pve' has it."
    given "IP address" --ip "$ip" || { ask_with=ip_line; ask "IP address, such as 192.168.1.50, or dhcp" dhcp check_ip; ask_with='' ip=$answer; }
    if [ "$ip" = dhcp ]; then
        debug "No gateway is needed, as DHCP gives one."
    else
        given "Gateway address" --gateway "$gateway" || { ask_gateway; gateway=$answer; }
        [ -n "$back" ] || gateway_warn
    fi
    given "Privileged container" --privileged "${privileged:+yes}" || { ask_yes "Make the container privileged? Root inside is then root on this host" n; privileged=$answer; }
    given "Start when Proxmox starts" "$(flag_of start-on-boot "$onboot")" "$(yes_no "$onboot")" || { save_as='start-on-boot'; ask_yes "Start the container when Proxmox starts?" y; onboot=$answer; }
    [ -z "$back" ] || return 0

    # Setup questions. The scripts to run come before the SSH keys and the settings, which depend on them.
    if can_ask; then
        if ! given "GitHub profile" --github-user "$github_user" && [ "$add_github" -eq 0 ]; then
            if [ -n "$git_name" ] && [ -n "$git_email" ]; then
                from_flag "GitHub profile" "--git-name and --git-email"
            else
                [ -n "${github_found+set}" ] || find_github_user
                github_found_show
                ask_show=github_found_show
                ask_github_profile "$github_found" "$github_rows"
            fi
        fi
        user_default=$(printf '%s\n' "$github_user" | tr '[:upper:]' '[:lower:]')
        if [ -z "$user_default" ]; then
            debug "No default for the user, as there is no GitHub name."
        elif [ -n "$(check_new_user "$user_default")" ]; then
            debug "No default for the user: the GitHub name '$user_default' cannot be a user name here."
            user_default=
        else
            debug "Default user: '$user_default', from the GitHub name."
        fi
    else
        debug "No GitHub name is looked for, as nobody can be asked if it is right."
    fi
    given "User" --user "$user" || { save_as=user; ask "User to create inside the container" "$user_default" check_new_user; user=$answer; }
    [ -z "$back" ] || return 0
    git_given=$git picks_offered='' picks_on='' entries=''
    for step in $skippable git tailscale docker node cloudflared vscode-tunnel; do
        pick=1 pick_given='' pick_flag="--$step"
        case $step in
            # A text has up to 55 characters, to fit 80 columns.
            harden-ssh) text="Keeps strangers out: only your user, with an SSH key" ;;
            firewall) text="Closes every door except SSH, so less can be attacked" ;;
            fail2ban) text="Blocks an address after too many wrong logins" ;;
            shell-profile) text="Short commands, such as aup to update everything" ;;
            login-messages) text="Warns strangers at login. Shows you disk and memory use" ;;
            quiet-messages)
                text="Hides the system's own welcome text at login"
                case $system in ubuntu-*) text="Hides Ubuntu's own welcome text and news at login" ;; esac ;;
            auto-updates) text="Installs updates daily. Restarts later if one needs it" ;;
            # The GitHub account has a name and email for Git.
            git) text="Keeps the history of your code. You get the newest Git"; pick_given=$git pick_flag=$git_flag; [ -n "$github_user" ] || pick=0 ;;
            tailscale) text="Reach it from anywhere, privately. You sign in later"; pick_given=$tailscale pick=0 ;;
            docker) text="Runs apps in boxes of their own, easy to add and remove"; pick_given=$docker pick=0 ;;
            node) text="Runs JavaScript apps, such as many websites and bots"; pick_given=$node pick_flag=$node_flag pick=0 ;;
            cloudflared) text="Puts an app online without an open port. Set up later"; pick_given=$cloudflared pick=0 ;;
            vscode-tunnel) text="VS Code Tunnel: opens it from anywhere. Sign in later"; pick_given=$vscode_tunnel pick=0 ;;
        esac
        if skipped "$step"; then
            from_flag "Script $step" --skip no
            continue
        elif [ -n "$pick_given" ]; then
            from_flag "Script $step" "$pick_flag" "$(yes_no "$pick_given")"
            continue
        fi
        picks_offered="$picks_offered $step"
        [ "$pick" -eq 0 ] || picks_on="$picks_on $step"
        entries="$entries$step	$text
"
    done
    if [ -n "$entries" ]; then
        table_rows 'Script|What it does' "${entries%?}"
        save_as=scripts
        tick "Scripts to run. Their settings come later" "${picks_on# }" "$table_body" check_picks "$table_head"
        [ -z "$back" ] || return 0
        set_picks "$answer"
    else
        debug "No list of scripts, as options settled each one."
        check check_picks ''
    fi
    debug "Scripts that do not run: $(quoted "${skip# }"). Git '${git:-0}', Tailscale '${tailscale:-0}', Docker '${docker:-0}', Node.js '${node:-0}', Cloudflared '${cloudflared:-0}', VS Code Tunnel '${vscode_tunnel:-0}', with 1 for one that runs."

    # In the order of the list below.
    [ -z "$key_file" ] || from_flag "Public SSH keys from a file" --add-file-public-ssh-keys "$key_file"
    [ "$add_github" -eq 0 ] || from_flag "Public SSH keys from GitHub" --add-github-user-public-ssh-keys "$github"
    [ -z "$url" ] || from_flag "Public SSH keys from a web page" --add-url-public-ssh-keys "$url"
    [ -z "$add_febkosq8_ssh_keys" ] || from_flag "Public SSH keys of Febkosq8" --add-febkosq8-public-ssh-keys yes
    # All sources are read first. Then one list shows their keys, and the user can untick some. Without any key, the sources can be chosen again.
    while :; do
        github_asked=
        if [ "$add_github" -eq 1 ] && [ -z "$github" ]; then
            github_asked=1
            ask_github_keys
            [ -z "$back" ] || return 0
        fi
        # Where the SSH keys come from, without what an option already set.
        entries=
        [ -n "$key_file" ] || entries="file	The keys in your .pub file, if it is on this host
"
        [ -n "$github" ] || entries="${entries}github	$(if [ -n "$github_user" ]; then echo "All keys of 'github.com/$github_user' can log in"; else echo 'All keys of a GitHub profile. Handy if it is yours'; fi)
"
        [ -n "$url" ] || entries="${entries}url	Keys from a web page. Its owner decides who gets in
"
        [ -n "$add_febkosq8_ssh_keys" ] || entries="${entries}febkosq8	Lets Febkosq8 log in. Only for Febkosq8's own servers
"
        sources_on=
        if [ -n "$entries" ]; then
            table_rows 'Source|What it adds' "${entries%?}"
            tick "Public SSH keys that can log in as '$user'" '' "$table_body" check_sources "$table_head"
            sources_on=$answer
        else
            debug "No list of key sources, as options settled each one."
        fi
        for source in $sources_on; do
            [ -z "$back" ] || return 0
            case $source in
                file)
                    ask "File on this host with SSH public keys, such as /root/my-key.pub. Leave empty for none" '' check_key_file
                    key_file=$answer
                    file_fetch ;;
                github)
                    if [ -z "$github_user" ]; then
                        ask_github_keys
                    else
                        # The account is known already.
                        github_fetch "$github_user"
                        [ -z "$problem" ] || error "$problem"
                    fi ;;
                url) ask_keys url_fetch "The https address of the keys. Whoever controls it decides who can log in" check_url ;;
                febkosq8)
                    febkosq8_fetch
                    if [ -z "$problem" ]; then add_febkosq8_ssh_keys=1; else error "$problem"; fi ;;
            esac
        done
        [ -z "$back" ] || return 0
        # Ticked, but then left empty.
        find_problem check_sources ''
        if [ -n "$problem" ]; then
            error "$problem"
        else
            key_table "$(source_rows)"
            [ "$key_table_count" -gt 0 ] || break
            if [ -n "$sources_on$github_asked" ]; then
                key_tick "SSH keys that '$user' gets in the container" "$(source_rows)" '' check_ticked_keys
                [ -z "$back" ] || return 0
                keys_drop
            else
                log "SSH keys that '$user' gets in the container:"
                key_table_show
            fi
            break
        fi
        # What an option gave stays.
        for source in $sources_on ${github_asked:+github}; do
            case $source in
                file) key_file='' file_keys='' ;;
                github) github='' github_keys='' github_notes='' ;;
                url) url='' url_keys='' url_notes='' ;;
                febkosq8) add_febkosq8_ssh_keys='' ;;
            esac
        done
    done
    add_febkosq8_ssh_keys=${add_febkosq8_ssh_keys:-0}
    debug "Public SSH keys: file $(quoted "$key_file"), GitHub $(quoted "$github"), web page $(quoted "$url"), Febkosq8 '$add_febkosq8_ssh_keys'."
    # The account whose keys can log in can be someone else's, so its name and email need a yes.
    if [ "$git" -eq 1 ] && [ -n "$github" ] && [ -z "$github_user" ] && { [ -z "$git_name" ] || [ -z "$git_email" ]; }; then
        ask_yes "Use the name and email of 'github.com/$github' for your Git commits?" n
        [ "$answer" -eq 0 ] || github_user=$github
    fi
    given "Private SSH keys" --add-private-ssh-key "$(printf '%s\n' "$private_keys" | paste -sd , - | sed 's/,/, /g')" || ask_private_keys "$user"
    private_shown=$(printf '%s\n' "${private_keys:-$none_text}" | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }')
    if [ "$git" -eq 0 ]; then
        debug "No GPG key is asked for, as Git is off."
    else
        given "GPG key" --git-add-private-gpg-key "$gpg_file" || ask_gpg_key
    fi
    [ -z "$gpg_id" ] || warn "Anyone with root in the container gets the file of GPG key '$gpg_id'.$(if [ "$gpg_password" = yes ]; then echo ' Its password still protects it.'; else echo ' It has no password, so they can sign as you.'; fi)"
    # On by default, as the owner of this repository chose for these containers. create-user.sh by itself keeps it off.
    given "Sudo without a password" "$(flag_of passwordless-sudo "$passwordless")" "$(yes_no "$passwordless")" || { ask_yes "Let '$user' use sudo without a password?" y; passwordless=$answer; }
    given "Time zone" --timezone "$timezone" || { save_as=timezone; ask "Time zone" "$host_timezone" check_timezone; timezone=$answer; }
    [ -z "$back" ] || return 0

    # The GitHub account fills in what no option gave.
    if [ "$git" -eq 1 ] && [ -n "$github_user" ] && [ -z "$profile_name" ] && { [ -z "$git_name" ] || [ -z "$git_email" ]; }; then
        github_profile_once "$github_user"
        if [ -n "$problem" ]; then
            warn "$problem"
            # Without anyone to ask, Git then runs only when an option asked for it.
            [ -n "$git_given" ] || can_ask || { git=0; debug "Git is off now, as it has no name and email, and nobody can be asked."; }
        fi
    else
        debug "GitHub is not asked for a Git name and email: Git is off, there is no account, or both are known."
    fi
    [ -z "$gpg_id" ] || gpg_profile
    # Failed logins from this host must not lock it out. Other addresses come on top of these.
    if [ "$never_ban_host_on" -eq 1 ] && ! skipped fail2ban; then
        never_ban_host=$(host_addresses | paste -sd ' ' -)
        debug "Addresses of this host on bridge '$bridge' and on its default route: $(quoted "$never_ban_host")."
        [ -n "$never_ban_host" ] || warn "Found no address of this Proxmox host, so Fail2Ban can ban it."
    fi
    if [ "$system" = archlinux ] && ! skipped auto-updates; then
        # auto-updates.sh ignores the restart there, so the summary and the note must not promise one.
        log "Arch Linux needs no restart setting, as its automatic updates never restart a container.${reboot_at:+ --auto-updates-reboot-at does nothing.}${reboot_after:+ --auto-updates-reboot-after does nothing.}"
        reboot_at='' reboot_after='' no_reboot=1
    fi
    ask_settings
    [ -z "$back" ] || return 0
    [ -z "$gpg_id" ] || gpg_mail_check
    # Only now, as the table can turn it off.
    [ -z "$never_ban_host" ] ||
        log "Fail2Ban never bans this Proxmox host: '$(note_list "$never_ban_host")'.${never_ban:+ The addresses you gave come on top.}"
    # An address of this host that was given as well needs no second mention.
    others=
    for value in $never_ban; do
        case " $never_ban_host " in *" $value "*) ;; *) others="$others $value" ;; esac
    done
    never_ban=$others
    if ! skipped harden-ssh && [ -z "$ssh_port" ]; then
        ssh_port=$host_ssh_port
        [ "$ssh_port" = 22 ] || log "SSH port of the container: '$ssh_port', the same as on $this_host. Another one is possible with --ssh-port."
    fi
    allow_root=${allow_root:-0} allow_password=${allow_password:-0} pm2=${pm2:-0}
    # The same defaults as in the settings tables, for a setting that had no question. GitHub over SSH needs a key.
    docker_no_sudo=${docker_no_sudo:-$docker} pnpm=${pnpm:-$node} zsh=${zsh:-$(count_kept shell-profile)}
    [ -n "$github_ssh" ] || [ -z "$private_keys" ] || github_ssh=$git
    github_ssh=${github_ssh:-0}
    root_login=no password_login=no
    [ "$allow_root" -eq 0 ] || root_login='with a key'
    if [ "$allow_password" -eq 1 ]; then
        password_login=yes
        [ "$allow_root" -eq 0 ] || root_login='with a key or a password'
    fi
    ! skipped harden-ssh || root_login=unchanged password_login=unchanged

    template=$(template_of "$system")
    features=nesting=1
    if [ "$docker" -eq 1 ] && [ "$privileged" -eq 0 ]; then
        features="$features,keyctl=1"
        debug "The container gets 'keyctl', as Docker needs it in one that is not privileged."
    fi
    debug "Newest template of '$system': '$template'."
    net="name=eth0,bridge=$bridge,ip=$ip${gateway:+,gw=$gateway}${vlan:+,tag=$vlan}${mac_address:+,hwaddr=$mac_address}"
    net_shown="$bridge${vlan:+, VLAN $vlan}, $ip${gateway:+, gateway $gateway}"
    cores_s=s
    [ "$cores" -gt 1 ] || cores_s=
    # In the order the steps run.
    extras=
    [ "$git" -eq 0 ] || extras="$extras git"
    [ "$tailscale" -eq 0 ] || extras="$extras tailscale"
    [ "$zsh" -eq 0 ] || extras="$extras zsh"
    [ "$docker" -eq 0 ] || extras="$extras docker"
    [ "$node" -eq 0 ] || extras="$extras node"
    [ "$pnpm" -eq 0 ] || extras="$extras pnpm"
    [ "$pm2" -eq 0 ] || extras="$extras pm2"
    [ "$cloudflared" -eq 0 ] || extras="$extras cloudflared"
    [ "$vscode_tunnel" -eq 0 ] || extras="$extras vscode-tunnel"
    git_as="${git_name:+$git_name <$git_email>}"
    gpg_shown="$gpg_id, $gpg_name"
    [ "$gpg_name" != - ] || gpg_shown="$gpg_id, $none_text"

    gap
    printf '  %-16s %s\n' 'Container ID' "$id" 'Host name' "$hostname" 'Template' "$template_storage:vztmpl/$template" \
        'Disk' "$storage, ${disk} GB" 'CPU and memory' "$cores core$cores_s, $memory MB, swap $swap MB" \
        'Network' "$net_shown" 'MAC address' "${mac_address:-Proxmox makes one}" \
        'Privileged' "$( [ "$privileged" -eq 1 ] && echo yes || echo no)" \
        'Start on boot' "$( [ "$onboot" -eq 1 ] && echo yes || echo no)" 'User' "$user" \
        'Public SSH keys' "$(key_sources source_text)" 'Private SSH keys' "$private_shown" 'Git' "${git_as:-not set up}" \
        'Sudo password' "$( [ "$passwordless" -eq 1 ] && echo 'not needed' || echo needed)" \
        'Time zone' "${timezone:-unchanged}" 'SSH port' "${ssh_port:-unchanged}" \
        'Root login' "$root_login" 'Password login' "$password_login"
    [ -z "$gpg_id" ] || summary_row 'GPG key' "$gpg_shown"
    given_rows summary_row
    summary_row 'Skipped steps' "$(note_list "$skip")"
    summary_row Extras "$(note_list "$extras")"
    line_before='' file_gap=''
    if can_ask; then
        ask_buttons "Create the container?" y Create Cancel
        [ -z "$back" ] || return 0
        [ "$answer" -eq 1 ] || { state_no=1; exit 1; }
        save_write
    fi
}

# Creates the container with these answers and runs the setup scripts in it.
create_container() {
    work_dir=$(mktemp -d)
    temp_sudo_added=0
    temp_key_added=0
    temp_gpg_added=0
    user_state=
    zone_shown=$timezone
    # harden-ssh sets the port, so without it SSH stays on 22.
    note_port=22
    skipped harden-ssh || note_port=$ssh_port
    steps_done='' steps_run='' user_home='' step_versions='' removed='' versions_name=.febkosq8-script-versions
    address=
    [ "$ip" = dhcp ] || address=${ip%/*}
    # The start time, as in the state file's name. Such as 25-Dec-2026 17:05:04 UTC.
    made=${state_file##*/}
    made=${made%-"$state_script".log}
    made=$(printf '%s\n' "${made:-$(state_stamp)}" | sed 's/_/ /g; s/-\([0-9][0-9]\)-\([0-9][0-9]\) UTC$/:\1:\2 UTC/')
    # 1 from when the container exists until the setup is done, so the note is only ever set on the new container.
    unfinished=0
    trap 'state_rc=$?; status_stop; [ "$unfinished" -eq 0 ] || gap; cleanup; [ "$unfinished" -eq 0 ] || setup_stopped; rm -rf "$work_dir"; state_end "$state_rc"' 0

    stage_start 'Create the container' 5

    mkdir "$work_dir/private"
    private_keys_read "$private_keys" "$work_dir/private"
    [ -z "$problem" ] || fail "$problem"

    stage_step template
    if pveam list "$template_storage" | awk '{ print $1 }' | grep -Fxq "$template_storage:vztmpl/$template"; then
        log "Template '$template' is already downloaded."
    else
        log "Downloading '$template'."
        run pveam download "$template_storage" "$template" || fail "Could not download '$template'."
    fi

    stage_step "container $id"
    # Proxmox knows Rocky Linux as centos.
    ostype=${system%%-*}
    [ "$ostype" != rockylinux ] || ostype=centos
    set -- pct create "$id" "$template_storage:vztmpl/$template" --hostname "$hostname" --ostype "$ostype" \
        --cores "$cores" --memory "$memory" --swap "$swap" --rootfs "$storage:$disk" --net0 "$net" \
        --unprivileged "$((1 - privileged))" --features "$features" --onboot "$onboot" ${dns:+--nameserver "$dns"}
    if [ -n "$key_file$github$url" ]; then
        # Proxmox takes one file, and refuses one with comment lines. A key from several places goes in once.
        : >"$work_dir/keys"
        [ -z "$key_file" ] || printf '%s\n' "$file_keys" >"$work_dir/keys"
        [ -z "$url" ] || keys_new "$url_keys" "$work_dir/keys" >>"$work_dir/keys"
        [ -z "$github" ] || keys_new "$github_keys" "$work_dir/keys" >>"$work_dir/keys"
        debug "Public SSH keys for root of the container, each one once: '$(grep -c . "$work_dir/keys")'. The user gets the same ones."
        set -- "$@" --ssh-public-keys "$work_dir/keys"
    fi
    # The questions and the download take time. $unfinished is still 0, so this stop does not offer to remove the container.
    ! guest_find "$id" || fail "ID '$id' was taken in the meantime. Nothing was created."
    # Stopped at this point, Proxmox can have made the container already, or a part of it.
    state_left="Container '$id' may be there already. To check, run on $this_host: pct config $id"
    # With a umask of 077, Proxmox makes the container's /etc unreadable to its network service.
    (umask 022 && run "$@") || fail "Proxmox did not create the container."
    todo_path
    unfinished=1 state_left=
    debug "MAC address of the container in its config: $(quoted "$(sed -n '/^\[/q; s/^net0: .*hwaddr=\([^,]*\).*/\1/p' "/etc/pve/lxc/$id.conf" 2>/dev/null)")."
    stage_step 'container start'
    # An old to-do script is for a container that had this ID before.
    if [ -e "$todo_file" ]; then show_command rm -f "$todo_file"; else debug "There is no old to-do script '$todo_file'."; fi
    rm -f "$todo_file" 2>/dev/null || :
    write_note running
    if [ "$tailscale" -eq 1 ]; then
        # Tailscale needs the tunnel device. Proxmox 8.1 and newer can pass it through.
        run pct set "$id" --dev0 /dev/net/tun ||
            fail "Could not give the container /dev/net/tun. Proxmox 8.1 or newer is needed."
    fi
    run pct start "$id" || fail "Container '$id' did not start."

    stage_step network
    tries=0
    network_t0=$(date +%s)
    debug "Waiting until the container can look up 'github.com', for up to '60' tries or '2m 0s'."
    until in_container getent hosts github.com >/dev/null 2>&1; do
        tries=$((tries + 1))
        [ "$tries" -ne 1 ] || debug "The first try got no answer. It is tried again every 2 seconds."
        # A lookup that gets no answer can take many seconds itself, so the time counts too.
        if [ "$tries" -ge 60 ] || [ $(($(date +%s) - network_t0)) -ge 120 ]; then
            address=$(container_address)
            [ -n "$address" ] || fail "Container '$id' has no working network: it got no address. Check the bridge, the VLAN and DHCP."
            fail "Container '$id' has no working network or DNS. Its address is '$address', so check the gateway, the DNS server and the VLAN."
        fi
        sleep 2
    done
    address=$(container_address)
    debug "The network works after '$(took "$network_t0")', with '$tries' failed tries. Address of the container: $(quoted "$address")."
    first_packages

    # The README gives the reason for this order. Each stage starts with the number of its steps that will run.
    stage_start 'System and user' $((2 + 2 * git))
    step_begin base-system
    # base-system.sh refuses a zone that the container does not know, and the setup would stop there.
    if [ -n "$timezone" ] && ! in_list "$(in_container timedatectl list-timezones 2>/dev/null)" "$timezone"; then
        warn "The container does not know the time zone '$timezone', so its own stays as it is."
        zone_shown=
    fi
    set -- --defaults
    [ "$no_system_update" -eq 0 ] || set -- "$@" --no-system-update
    root_step base-system.sh "$@" ${zone_shown:+--timezone "$zone_shown"}
    set -- --defaults --user "$user"
    if [ "$git" -eq 0 ]; then
        debug "Git is off, so the account of '$user' gets no full name."
    elif [ -z "$(check_full_name "$git_name")" ]; then
        set -- "$@" --full-name "$git_name"
    else
        log "The account of '$user' gets no full name, as it cannot hold every character of '$git_name'. Git still uses that name."
    fi
    [ -z "$key_file$github$url" ] || set -- "$@" --add-user-public-ssh-keys root
    [ "$add_febkosq8_ssh_keys" -eq 0 ] || set -- "$@" --add-febkosq8-public-ssh-keys
    [ "$passwordless" -eq 0 ] || set -- "$@" --passwordless-sudo
    if [ -n "$private_keys" ] || [ "$add_febkosq8_ssh_keys" -eq 1 ]; then
        step_begin create-user
        # Only root can enter the folder, so no one else can read a key while Proxmox writes it.
        step_name 'SSH key copy'
        stage_where "$step_shown"
        temp_key_added=1
        run_in_container mkdir -m 700 "$temp_key_dir" || fail "Could not make a folder for the SSH keys in container '$id'."
    fi
    if [ "$add_febkosq8_ssh_keys" -eq 1 ]; then
        # Febkosq8's list is read again in there. A key that the user did not see here, or left out, must not come in with it.
        printf '%s\n' "$file_keys" "$url_keys" "$github_keys" "$febkosq8_notes" | grep . >"$work_dir/user_keys"
        run pct push "$id" "$work_dir/user_keys" "$temp_key_dir/public-keys" --perms 0600 ||
            fail "Could not copy the list of public SSH keys into container '$id'."
        set -- "$@" --only-public-ssh-keys "$temp_key_dir/public-keys"
    fi
    if [ -n "$private_keys" ]; then
        for key_part in "$work_dir"/private/id_*; do
            key_target=$temp_key_dir/${key_part##*/}
            run pct push "$id" "$key_part/key" "$key_target" --perms 0600 &&
                { [ ! -s "$key_part/pub" ] || run pct push "$id" "$key_part/pub" "$key_target.pub" --perms 0600; } ||
                fail "Could not copy a private SSH key into container '$id'."
            set -- "$@" --add-private-ssh-key "$key_target"
        done
        rm -rf "$work_dir/private"
    fi
    root_step create-user.sh "$@"
    cleanup
    user_home=$(in_container getent passwd "$user" | cut -d: -f3,6)
    user_id=${user_home%%:*} user_home=${user_home#*:}
    [ -n "$user_home" ] || fail "Could not find the home folder of '$user'."
    debug "Home folder of '$user' in the container: '$user_home'. User ID: '$user_id'."
    if [ "$git" -eq 1 ]; then
        root_step latest-git.sh
        set -- --defaults --git-name "$git_name" --git-email "$git_email"
        [ "$github_ssh" -eq 0 ] || set -- "$@" --git-use-github-ssh
        if [ -n "$gpg_id" ]; then
            step_begin git " as $user"
            # The folder belongs to root until the key is in it, so the user cannot send the key somewhere else.
            step_name 'GPG key copy'
            stage_where "$step_shown"
            temp_gpg_added=1
            run_in_container mkdir -m 700 "$temp_gpg_dir" &&
                run pct push "$id" "$gpg_dir/key" "$temp_gpg_dir/key" --perms 0600 &&
                run_in_container chown -R "$user:" "$temp_gpg_dir" ||
                fail "Could not copy the GPG key into container '$id'."
            rm -rf "$gpg_dir"
            debug "The container has the GPG key now, so the copy in '$gpg_dir' is removed."
            set -- "$@" --git-add-private-gpg-key "$temp_gpg_dir/key"
        fi
        user_step git.sh "$@"
    fi

    stage_start 'Network and security' $((tailscale + $(count_kept harden-ssh firewall fail2ban)))
    [ "$tailscale" -eq 0 ] || root_step tailscale.sh --defaults ${routes:+--tailscale-routes "$routes"} ${exit_node:+--tailscale-exit-node} \
        ${accept_routes:+--tailscale-accept-routes} --tailscale-sign-in-later
    if ! skipped harden-ssh; then
        set -- --defaults --ssh-port "$ssh_port" --user "$user"
        [ "$allow_root" -eq 0 ] || set -- "$@" --ssh-allow-root-login
        [ "$allow_password" -eq 0 ] || set -- "$@" --ssh-allow-password-login
        root_step harden-ssh.sh "$@" ${max_tries:+--ssh-max-login-tries "$max_tries"} ${block_forwarding:+--ssh-block-forwarding} \
            ${allow_x11:+--ssh-allow-x11-forwarding}
    fi
    if ! skipped firewall; then
        set -- --defaults ${open_ports:+--firewall-allow-ports "$open_ports"}
        for value in $interfaces; do set -- "$@" --firewall-interface "$value"; done
        root_step firewall.sh "$@" ${forward:+--firewall-forward-tailscale}
    fi
    if ! skipped fail2ban; then
        set -- --defaults ${ban_after:+--fail2ban-ban-after-failed-logins "$ban_after"} ${ban_time:+--fail2ban-ban-duration "$ban_time"}
        for value in $never_ban_host $never_ban; do set -- "$@" --fail2ban-never-ban "$value"; done
        root_step fail2ban.sh "$@" ${never_ban_tailscale:+--fail2ban-never-ban-tailscale}
    fi

    stage_start Tools $((docker + node + cloudflared + vscode_tunnel + $(count_kept shell-profile)))
    if ! skipped shell-profile; then
        if [ "$zsh" -eq 1 ]; then user_step shell-profile.sh --defaults --default-zsh; else user_step shell-profile.sh --defaults; fi
    fi
    if [ "$docker" -eq 1 ]; then
        set -- --defaults
        [ "$docker_no_sudo" -eq 0 ] || set -- "$@" --user "$user"
        root_step docker.sh "$@"
    fi
    if [ "$node" -eq 1 ]; then
        set -- --defaults ${node_version:+--node-version "$node_version"}
        [ "$pnpm" -eq 0 ] || set -- "$@" --pnpm
        [ "$pm2" -eq 0 ] || set -- "$@" --pm2
        user_step node.sh "$@"
    fi
    [ "$cloudflared" -eq 0 ] || root_step cloudflared.sh
    [ "$vscode_tunnel" -eq 0 ] || user_step vscode-tunnel.sh --vscode-tunnel-sign-in-later

    # What only the user can do is left for the to-do script, so the run never waits for it.
    todo_made=0 restart_failed=0 update_failed=0
    todo_fill
    debug "To do for the user so far: $(quoted "$todo_items")."

    stage_start Finish $((2 - no_system_update + $(count_kept login-messages quiet-messages auto-updates)))
    skipped login-messages || root_step login-messages.sh
    skipped quiet-messages || root_step quiet-messages.sh
    skipped auto-updates || root_step auto-updates.sh --defaults ${reboot_at:+--auto-updates-reboot-at "$reboot_at"} \
        ${reboot_after:+--auto-updates-reboot-after "$reboot_after"} ${no_reboot:+--auto-updates-no-reboot}
    if [ "$no_system_update" -eq 0 ]; then full_update; else log "The full update is skipped, because of --no-system-update."; fi
    wrap_up
    stage_end
    status_stop
    gap
    printf '%s  %-26s %s\n' "$stage_table" 'Total' "$(took "$state_t0")"
    line_before='' file_gap=''
    gap

    address=$(container_address)
    unfinished=0
    write_note finished
    [ "$state_off" -eq 1 ] || log "State files of the steps, inside the container: ${state_given_dir:-$root_state}${user_state:+ and $user_state}"

    block_start "$color_green" "Container '$id' is ready${address:+ at '$address'}"
    printf '%s\n' "To open a shell in it, run this on $this_host:"
    block_command "${todo_sudo}pct enter $id"
    printf '%s\n' "To log in over SSH, run this on your own computer:"
    block_command "ssh -p $note_port $user@${address:-<address>}"
    if [ "$cloudflared" -eq 1 ]; then
        printf '%s\n' "To put an app online with Cloudflared, sign in first. Run this inside the container:"
        block_command 'cloudflared tunnel login'
    fi
    block_end
    if [ "$update_failed" -eq 1 ]; then
        case $system in
            archlinux) value='pacman -Syu' ;;
            fedora-*|rockylinux-*) value='dnf upgrade --refresh' ;;
            *) value="sh -c 'apt-get update && apt-get full-upgrade'" ;;
        esac
        block_start "$color_yellow" "Run this later on $this_host to update container '$id'"
        block_command "${todo_sudo}pct exec $id -- $value"
        printf '%s\n' "The setup could not update every package. This tries it again."
        block_end
    fi
    if [ "$restart_failed" -eq 1 ]; then
        block_start "$color_yellow" "Run this on $this_host to restart container '$id'"
        block_command "${todo_sudo}pct reboot $id"
        printf '%s\n' "The updates need a restart to finish, and the one of the setup did not work."
        block_end
    fi
    [ "$todo_count" -eq 0 ] || todo_show
}

main "$@"
