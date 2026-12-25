#!/bin/sh
# Creates an Ubuntu container on a Proxmox host and runs the Linux setup scripts inside it.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/proxmox/ubuntu-container.sh | sh -s -- --user <userName> [options] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# Run it as root on the Proxmox host. Every option is listed in the README next to this script.
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.4.0'
title='Proxmox Ubuntu container setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Creates an Ubuntu container on a Proxmox host and runs the Linux setup scripts inside it.'
usage='ubuntu-container.sh --user <userName> [--id <containerId>] [--hostname <hostName>] [--ubuntu <ubuntuVersion>]
  [--template-storage <templateStorageName>] [--storage <diskStorageName>]
  [--disk <sizeInGb>] [--cores <coreCount>] [--memory <sizeInMb>] [--swap <sizeInMb>]
  [--bridge <bridgeName>] [--vlan <vlanTag>] [--ip dhcp|<address>/<bits>] [--gateway <gatewayAddress>]
  [--dns <dnsAddress>] [--privileged] [--start-on-boot|--no-start-on-boot]
  [--github-user <githubNameOrUrl>] [--add-file-public-ssh-keys <pathToPublicKeys>] [--add-github-user-public-ssh-keys]
  [--add-url-public-ssh-keys <urlToPublicKeys>] [--add-febkosq8-public-ssh-keys]
  [--add-private-ssh-key <pathToPrivateKey>] [--passwordless-sudo] [--timezone <area>/<city>] [--ssh-port <sshPort>]
  [--ssh-allow-root-login] [--ssh-allow-password-login] [--skip <stepName>]
  [--firewall-allow-ports <port>,<port>] [--fail2ban-never-ban <addressOrRange>] [--auto-updates-reboot-at <hour>:<minute>]
  [--tailscale] [--docker] [--docker-without-sudo] [--node] [--node-version <nodeVersion>] [--pnpm] [--pm2]
  [--cloudflared] [--latest-git] [--zsh]
  [--git-name <gitName>] [--git-email <gitEmail>] [--git-use-github-ssh] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]
  --add-febkosq8-public-ssh-keys lets Febkosq8 log in as the user, with the SSH keys Febkosq8 owns.'

base_url='https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup'
skippable='harden-ssh firewall fail2ban shell-profile login-messages quiet-messages auto-updates'
temp_sudo=/etc/sudoers.d/99-ubuntu-container-setup
# Holds the private SSH keys inside the container until create-user.sh has copied them.
temp_key_dir=/root/99-ubuntu-container-setup-key
# Where the scripts run as root inside the container keep their state files.
root_state=/var/log/febkosq8-utils-scripts

# The name in the log lines and of the state file.
state_script='ubuntu-container'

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
    say_as core ERROR "Could not load $load_name from GitHub: $1" >&2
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
    load_say INFO "Loading $# shared file$load_s from GitHub."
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
    load_say SUCCESS "Loaded $# file$load_s in $(took "$load_t0")."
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

# The checks. Each one prints what is wrong with the value, or nothing.
check_id() {
    if ! in_range "$1" 100 999999999; then
        printf 'Not a valid container ID: %s. Use a number from 100 to 999999999.\n' "$1"
    elif ! pvesh get /cluster/nextid --vmid "$1" >/dev/null 2>&1; then
        printf 'ID %s is already in use. Choose another.\n' "$1"
    fi
}

check_hostname() {
    printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$' ||
        printf 'Not a valid host name: %s. Use up to 63 letters, digits and hyphens.\n' "$1"
}

check_ubuntu() {
    in_list "$versions" "$1" || printf 'No template for Ubuntu %s. Choose one of: %s\n' "$1" "$(one_line "$versions")"
}

check_template_storage() {
    in_list "$template_storages" "$1" ||
        printf 'Storage %s cannot hold templates. Choose one of: %s\n' "$1" "$(one_line "$template_storages")"
}

check_storage() {
    in_list "$disk_storages" "$1" ||
        printf 'Storage %s cannot hold container disks. Choose one of: %s\n' "$1" "$(one_line "$disk_storages")"
}

check_disk() {
    in_range "$1" 1 999999 || printf 'Not a disk size: %s. Use a whole number of GB, from 1.\n' "$1"
}

# Proxmox itself sets the limits for cores and memory.
check_cores() {
    in_range "$1" 1 8192 || printf 'Not a number of cores: %s. Use a whole number from 1 to 8192.\n' "$1"
}

check_memory() {
    in_range "$1" 16 999999999 || printf 'Not a memory size: %s. Use a whole number of MB, from 16.\n' "$1"
}

check_swap() {
    in_range "$1" 0 999999999 || printf 'Not a swap size: %s. Use a whole number of MB, or 0 for none.\n' "$1"
}

check_bridge() {
    in_list "$bridges" "$1" || printf 'There is no network bridge called %s. Choose one of: %s\n' "$1" "$(one_line "$bridges")"
}

check_vlan() {
    [ -z "$1" ] || in_range "$1" 1 4094 || printf 'Not a VLAN tag: %s. Use a number from 1 to 4094, or leave it empty.\n' "$1"
}

check_ip() {
    if [ "$1" = dhcp ]; then
        [ -z "$gateway" ] || echo "A gateway needs a fixed address, such as 192.168.1.50/24, not dhcp."
    elif ! is_ipv4 "${1%/*}" || ! in_range "${1##*/}" 1 32; then
        printf 'Not a valid address: %s. Use <address>/<bits>, such as 192.168.1.50/24, or dhcp.\n' "$1"
    fi
}

check_gateway() {
    if [ -z "$1" ]; then
        echo "A fixed address needs a gateway, such as 192.168.1.1. The option is --gateway <gatewayAddress>."
    elif ! is_ipv4 "$1"; then
        printf 'Not a valid gateway: %s. Use an address such as 192.168.1.1.\n' "$1"
    elif [ "$1" = "${ip%/*}" ]; then
        echo "The gateway cannot be the address of the container itself."
    fi
}

check_dns() {
    is_ipv4 "$1" || is_ipv6 "$1" || printf 'Not a valid DNS server: %s. Use an address such as 1.1.1.1.\n' "$1"
}

check_user() {
    if [ -z "$1" ]; then
        echo "Give the user to create, such as alex. The option is --user <userName>."
    elif [ "$1" = root ]; then
        echo "Choose a user other than root."
    elif ! printf '%s\n' "$1" | grep -Eq '^[a-z_][a-z0-9_-]{0,31}$'; then
        printf 'Not a valid user name: %s. Use up to 32 lowercase letters, digits, - and _, starting with a letter.\n' "$1"
    fi
}

# Stops when an option was given for a step that does not run.
check_unused() {
    [ "$docker_no_sudo" -eq 0 ] || [ "$docker" -eq 1 ] || fail "--docker-without-sudo needs Docker. The option is --docker."
    [ -z "$node_version" ] || [ "$node" -eq 1 ] || fail "--node-version needs Node.js. The option is --node."
    [ "$github_ssh" -eq 0 ] || [ -n "$git_name" ] || fail "--git-use-github-ssh needs Git. The options are --git-name <gitName> and --git-email <gitEmail>, or --github-user <githubNameOrUrl>."
    [ -z "$open_ports" ] || ! skipped firewall || fail "--firewall-allow-ports needs the firewall step."
    [ -z "$never_ban" ] || ! skipped fail2ban || fail "--fail2ban-never-ban needs the fail2ban step."
    [ -z "$reboot_at" ] || ! skipped auto-updates || fail "--auto-updates-reboot-at needs the auto-updates step."
}

allow_needs='--ssh-allow-root-login and --ssh-allow-password-login need the harden-ssh step. Without it they do nothing.'

# Usage: check_skip STEPS.
check_skip() {
    set -f
    for step in $1; do
        case " $skippable " in
            *" $step "*) ;;
            *) printf 'Cannot skip %s. Steps you can skip: %s\n' "$step" "$skippable"; return 0 ;;
        esac
    done
    case "$zsh $1 " in "1 "*" shell-profile "*) echo "zsh needs the shell-profile step."; return 0 ;; esac
    case "$allow_root$allow_password $1 " in 1*" harden-ssh "*) echo "$allow_needs" ;; esac
}

# Usage: check_steps STEPS. The steps to run, as ticked in the list.
check_steps() {
    [ "$zsh" != 1 ] || case " $1 " in *" shell-profile "*) ;; *) echo "zsh needs the shell-profile step."; return 0 ;; esac
    [ -z "$allow_root$allow_password" ] || case " $1 " in *" harden-ssh "*) ;; *) echo "$allow_needs" ;; esac
}

check_key_file() {
    if [ -z "$1" ]; then
        :
    elif [ ! -f "$1" ]; then
        printf '%s does not exist. Give the full path of a file on this host.\n' "$1"
    elif ! grep -Eq '^[^#]*(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' "$1"; then
        printf '%s has no SSH public keys.\n' "$1"
    fi
}

# Usage: check_sources SOURCES. harden-ssh would lock out a user without a key. Root does not get Febkosq8's keys.
check_sources() {
    ! skipped harden-ssh || return 0
    if [ -z "$1$key_file$github$url" ] && [ "$add_febkosq8_ssh_keys" != 1 ]; then
        printf 'With harden-ssh, %s needs an SSH key. Choose where it comes from. The options are --add-file-public-ssh-keys <pathToPublicKeys>, --github-user <githubNameOrUrl> with --add-github-user-public-ssh-keys, --add-url-public-ssh-keys <urlToPublicKeys> and --add-febkosq8-public-ssh-keys, or --skip harden-ssh.\n' "$user"
    elif [ "$allow_root" = 1 ] && [ -z "$key_file$github$url" ]; then
        case " $1 " in
            *' file '*|*' github '*|*' url '*) ;;
            *) echo "With --ssh-allow-root-login, root needs an SSH key. The options are --add-file-public-ssh-keys <pathToPublicKeys>, --github-user <githubNameOrUrl> with --add-github-user-public-ssh-keys and --add-url-public-ssh-keys <urlToPublicKeys>." ;;
        esac
    fi
}

check_timezone() {
    [ -z "$1" ] || timedatectl list-timezones | grep -Fxq -e "$1" ||
        printf 'Not a time zone: %s. Use one such as Europe/London. List them with: timedatectl list-timezones\n' "$1"
}

check_ssh_port() {
    in_range "$1" 1 65535 || printf 'Not a valid SSH port: %s. Use a number from 1 to 65535.\n' "$1"
}

check_git_name() {
    [ -n "$1" ] || [ -z "$git_email" ] || echo "Git needs a name too. The option is --git-name <gitName>."
}

check_git_email() {
    if [ -z "$1" ]; then
        echo "Git needs an email too. The option is --git-email <gitEmail>."
    elif ! printf '%s\n' "$1" | grep -Eq '^[^@[:space:]]+@[^@[:space:]]+$'; then
        printf 'Not an email address: %s. Use one such as you@example.com.\n' "$1"
    fi
}

# Lists the network bridges of this host, without the ones Proxmox makes for its firewall.
bridges_list() {
    {
        ip -o link show type bridge | awk -F': ' '{ sub(/@.*/, "", $2); print $2 }'
        ! command -v ovs-vsctl >/dev/null 2>&1 || ovs-vsctl list-br
    } | grep -v '^fwbr' | sort -u || true
}

# Usage: storages CONTENT. Lists the active storages that can hold this content.
storages() {
    pvesm status --content "$1" 2>/dev/null | awk 'NR > 1 && $3 == "active" { print $1 }'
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
    (umask 022 && pct exec "$id" -- env -u LC_ALL -u LANGUAGE LANG=C.UTF-8 "$@" </dev/null)
}

# Usage: step_failed DIR. DIR is the folder in the container where the step keeps its state file.
step_failed() {
    step_error="$step failed after $(took "$step_t0")."
    # A step that failed before it started, such as in the download, has no state file.
    if in_container test -e "$1/$step-latest.log"; then
        step_error="$step_error Its state file in the container: $1/$step-latest.log."
    else
        step_error="$step_error It left no state file in the container."
    fi
    fail "$step_error The container is still there. Fix the problem and run the script inside it, or remove the container with: pct destroy $id"
}

# Usage: root_step SCRIPT ARGS... Downloads a setup script inside the container and runs it as root.
root_step() {
    log "Running $1."
    script=$1
    step=${script##*/}
    step=${step%.sh}
    step_t0=$(date +%s)
    shift
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    [ -z "$state_given_dir" ] || set -- "$@" --state-dir "$state_given_dir"
    [ "$state_off" -eq 0 ] || set -- "$@" --no-state-file
    # shellcheck disable=SC2016 # The container's shell expands these.
    in_container sh -c 'f=$(mktemp) || exit 1
curl -fsSL "$1" -o "$f" || { rm -f "$f"; echo "Could not download $1" >&2; exit 1; }
shift; sh "$f" "$@"; rc=$?; rm -f "$f"; exit $rc' sh "$base_url/$script" "$@" ||
        step_failed "${state_given_dir:-$root_state}"
    success "$step finished in $(took "$step_t0")."
    steps_done="$steps_done $step"
}

# Usage: user_step SCRIPT ARGS... Runs a setup script inside the container as the new user.
user_step() {
    log "Running $1 as $user."
    script=$1
    step=${script##*/}
    step=${step%.sh}
    step_t0=$(date +%s)
    shift
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    [ "$state_off" -eq 0 ] || set -- "$@" --no-state-file
    # No --state-dir here, as root owns that folder. The user's steps use the user's default folder.
    user_state=$user_home/.local/state/febkosq8-utils-scripts
    # The step may call sudo with no one there to type a password, so allow it until the step ends.
    if [ "$passwordless" -eq 0 ]; then
        temp_sudo_added=1
        # shellcheck disable=SC2016 # The container's shell expands these.
        in_container sh -c 'printf "%s ALL=(ALL:ALL) NOPASSWD: ALL\n" "$1" > "$2" && chmod 440 "$2"' sh "$user" "$temp_sudo" ||
            fail "Could not let $user use sudo for $step."
    fi
    # shellcheck disable=SC2016 # The container's shell expands these.
    in_container runuser -u "$user" -- env HOME="$user_home" USER="$user" LOGNAME="$user" SHELL=/bin/bash XDG_STATE_HOME="$user_home/.local/state" sh -c 'cd "$HOME" || exit 1
f=$(mktemp) || exit 1
curl -fsSL "$1" -o "$f" || { rm -f "$f"; echo "Could not download $1" >&2; exit 1; }
shift; sh "$f" "$@"; rc=$?; rm -f "$f"; exit $rc' sh "$base_url/$script" "$@" ||
        step_failed "$user_state"
    cleanup
    success "$step finished in $(took "$step_t0")."
    steps_done="$steps_done $step"
}

# Usage: shell_quote VALUE. Prints VALUE so that a shell reads it back as one word.
shell_quote() {
    case $1 in
        ''|*[!A-Za-z0-9_./:@%+,=-]*) printf '%s\n' "$1" | sed "s/'/'\\\\''/g; 1s/^/'/; \$s/\$/'/" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

# Prints the README's command with every setting this run used, except the ID and a random host name.
rerun_command() {
    # --defaults answers no to what is off here, as most of those options have no "off" form.
    set -- --defaults --user "$user"
    [ "$hostname" = "$default_hostname" ] || set -- "$@" --hostname "$hostname"
    set -- "$@" --ubuntu "$ubuntu" --template-storage "$template_storage" --storage "$storage" --disk "$disk" \
        --cores "$cores" --memory "$memory" --swap "$swap" --bridge "$bridge" ${vlan:+--vlan "$vlan"} \
        --ip "$ip" ${gateway:+--gateway "$gateway"} ${dns:+--dns "$dns"}
    [ "$privileged" -eq 0 ] || set -- "$@" --privileged
    if [ "$onboot" -eq 1 ]; then set -- "$@" --start-on-boot; else set -- "$@" --no-start-on-boot; fi
    case $key_file in
        '') ;;
        /*) set -- "$@" --add-file-public-ssh-keys "$key_file" ;;
        *) set -- "$@" --add-file-public-ssh-keys "$PWD/$key_file" ;;
    esac
    # Without its keys, the account only gave the Git name and email, and those are in the command themselves.
    [ -z "$github" ] || set -- "$@" --github-user "$github" --add-github-user-public-ssh-keys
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
    [ "$passwordless" -eq 0 ] || set -- "$@" --passwordless-sudo
    set -- "$@" ${timezone:+--timezone "$timezone"} ${ssh_port:+--ssh-port "$ssh_port"}
    [ "$allow_root" -eq 0 ] || set -- "$@" --ssh-allow-root-login
    [ "$allow_password" -eq 0 ] || set -- "$@" --ssh-allow-password-login
    for value in $skip; do set -- "$@" --skip "$value"; done
    set -- "$@" ${open_ports:+--firewall-allow-ports "$open_ports"}
    for value in $never_ban; do set -- "$@" --fail2ban-never-ban "$value"; done
    set -- "$@" ${reboot_at:+--auto-updates-reboot-at "$reboot_at"}
    [ "$tailscale" -eq 0 ] || set -- "$@" --tailscale
    [ "$docker" -eq 0 ] || set -- "$@" --docker
    [ "$docker_no_sudo" -eq 0 ] || set -- "$@" --docker-without-sudo
    [ "$node" -eq 0 ] || set -- "$@" --node
    set -- "$@" ${node_version:+--node-version "$node_version"}
    [ "$pnpm" -eq 0 ] || set -- "$@" --pnpm
    [ "$pm2" -eq 0 ] || set -- "$@" --pm2
    [ "$cloudflared" -eq 0 ] || set -- "$@" --cloudflared
    [ "$latest_git" -eq 0 ] || set -- "$@" --latest-git
    [ "$zsh" -eq 0 ] || set -- "$@" --zsh
    [ -z "$git_name" ] || set -- "$@" --git-name "$git_name" --git-email "$git_email"
    [ "$github_ssh" -eq 0 ] || set -- "$@" --git-use-github-ssh
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    [ -z "$state_given_dir" ] || set -- "$@" --state-dir "$state_given_dir"
    [ "$state_off" -eq 0 ] || set -- "$@" --no-state-file
    # The Notes box fits about 68 characters, and one longer line makes the whole note wider than the box.
    # So the address is split too. Its next lines start at the left edge, as a space there would break it.
    printf 'curl -fsSL %s/\\\n%s/\\\nproxmox/ubuntu-container.sh | sh -s --' \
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

# Usage: note_html VALUE. Prints VALUE safe for HTML, and lets a long path wrap after a slash.
note_html() {
    printf '%s\n' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s|/|/<wbr>|g'
}

# Usage: note_list ' A B'. Prints "A, B", or "none".
note_list() {
    printf '%s\n' "$1" | sed 's/^ *//; s/ *$//; s/  */, /g; s/^$/none/'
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
    [ -z "$open_ports" ] || "$1" 'Open ports' "$(note_list "$(printf '%s\n' "$open_ports" | tr , ' ')")"
    [ -z "$never_ban" ] || "$1" 'Never banned' "$(note_list "$never_ban")"
    [ -z "$reboot_at" ] || "$1" 'Restart time' "$reboot_at"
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
    case $1 in
        running) note_icon='fa-clock-o warning' note_result='Setup is running' ;;
        finished) note_icon='fa-check-circle good' note_result='Setup finished' ;;
        stopped) note_icon='fa-times-circle critical' note_result="Setup stopped at $step" ;;
    esac
    # harden-ssh sets the port, so without it SSH stays on 22.
    note_port=22
    skipped harden-ssh || note_port=$ssh_port
    note_ssh="<code>ssh -p $note_port $user@$address</code>"
    if [ "$1" = running ] || [ -z "$address" ]; then
        note_ssh='not ready yet'
    elif [ "$1" = stopped ]; then
        note_ssh="$note_ssh (may not work yet)"
    elif [ "$ip" = dhcp ]; then
        note_ssh="$note_ssh (from DHCP, can change)"
    fi

    printf '<h4><i class="fa %s"></i> %s</h4>\n\n<table width="100%%">\n' "$note_icon" "$note_result"
    note_row SSH "$note_ssh"
    note_row 'Shell from the host' "<code>pct enter $id</code>"
    note_row Container "$hostname, Ubuntu $ubuntu, user $user"
    printf '</table>\n\n<p></p>\n'
    {
        printf '<table width="100%%">\n'
        note_row 'Time zone' "$(note_html "${timezone:-unchanged}")"
        note_row 'Public SSH keys' "$(note_html "${ssh_keys:-none}")"
        note_row 'Private SSH keys' "$(note_html "$private_shown")"
        note_row Git "$(note_html "${git_as:-not set up}")"
        note_row 'Root login' "$root_login"
        note_row 'Password login' "$password_login"
        given_rows note_row
        note_row Sudo "$( [ "$passwordless" -eq 1 ] && echo 'no password needed' || echo 'asks for a password')"
        note_row Privileged "$( [ "$privileged" -eq 1 ] && echo yes || echo no)"
        note_row 'Steps done' "$(note_list "$steps_done")"
        note_row 'Steps skipped' "$(note_list "$skip")"
        note_row Extras "$(note_list "$extras")"
        printf '</table>\n'
    } | note_fold 'What was set up'
    # shellcheck disable=SC2016 # The backticks are Markdown.
    printf '```sh\n%s\n```\n' "$(rerun_command)" | note_fold 'Make another one like it'
    container_state="<samp>$(note_html "${state_given_dir:-$root_state}")</samp>${user_state:+<br><samp>$(note_html "$user_state")</samp>}"
    [ "$state_off" -eq 0 ] || container_state='<samp>none</samp>'
    {
        printf '<table width="100%%">\n'
        note_row 'On the host' "<samp>$(note_html "${state_file:-none}")</samp>"
        note_row 'In the container' "$container_state"
        printf '</table>\n'
    } | note_fold 'Log files'
    # A div has no gap below it, so the closed note fits the box without scrolling.
    printf '\n<div>Made %s by <a href="%s">%s.sh</a> %s</div>\n' "$made" "$repo" "$state_script" "$version"
}

# Usage: write_note running|finished|stopped. Sets the note of the new container. A note that fails never stops the setup.
write_note() {
    # Proxmox allows 8192 characters and keeps the line breaks.
    pct set "$id" --description "$(note_text "$1")" ||
        warn "Could not write the note of container $id."
}

# Removes the temporary sudo rule and the copies of the private keys. If that fails, the next call tries again. The last one is on exit.
cleanup() {
    if [ "$temp_key_added" -eq 1 ]; then
        if in_container rm -rf "$temp_key_dir"; then
            temp_key_added=0
        else
            warn "Could not remove $temp_key_dir inside container $id. It has private SSH keys, so remove it yourself."
        fi
    fi
    [ "$temp_sudo_added" -eq 1 ] || return 0
    if in_container rm -f "$temp_sudo"; then
        temp_sudo_added=0
    else
        warn "Could not remove $temp_sudo inside container $id. Remove it yourself."
    fi
}

main() {
    load_shared common.sh questions.sh keys.sh
    start_masked "$@"
    defaults=0
    id='' hostname='' ubuntu='' template_storage='' storage='' disk='' cores='' memory='' swap=''
    bridge='' vlan='' ip='' gateway='' privileged='' onboot=''
    user='' key_file='' github_user='' add_github=0 github='' github_keys='' url_from='' url='' url_keys='' add_febkosq8_ssh_keys='' private_keys='' passwordless='' timezone='' ssh_port='' allow_root='' allow_password='' skip=''
    tailscale='' docker='' node='' pnpm='' pm2='' cloudflared='' latest_git='' zsh='' git_name='' git_email=''
    dns='' open_ports='' never_ban='' reboot_at='' docker_no_sudo='' node_version='' github_ssh=''
    while [ $# -gt 0 ]; do
        case $1 in
            --id|--hostname|--ubuntu|--template-storage|--storage|--disk|--cores|--memory|--swap|--bridge|--vlan|--ip|--gateway|--dns|--github-user|--add-file-public-ssh-keys|--add-url-public-ssh-keys|--add-private-ssh-key|--user|--timezone|--ssh-port|--skip|--firewall-allow-ports|--fail2ban-never-ban|--auto-updates-reboot-at|--node-version|--git-name|--git-email)
                [ $# -ge 2 ] || fail "$1 needs a value."
                case $1 in
                    --id) id=$2 ;;
                    --hostname) hostname=$2 ;;
                    --ubuntu) ubuntu=$2 ;;
                    --template-storage) template_storage=$2 ;;
                    --storage) storage=$2 ;;
                    --disk) disk=$2 ;;
                    --cores) cores=$2 ;;
                    --memory) memory=$2 ;;
                    --swap) swap=$2 ;;
                    --bridge) bridge=$2 ;;
                    --vlan) vlan=$2 ;;
                    --ip) ip=$2 ;;
                    --gateway) gateway=$2 ;;
                    --add-file-public-ssh-keys) key_file=$2 ;;
                    --dns) dns=$2 ;;
                    --github-user) github_user=$2 ;;
                    --firewall-allow-ports) open_ports=$2 ;;
                    --fail2ban-never-ban) never_ban="$never_ban $2" ;;
                    --auto-updates-reboot-at) reboot_at=$2 ;;
                    --node-version) node_version=$2 ;;
                    --add-url-public-ssh-keys) url_from=$2 ;;
                    --add-private-ssh-key) private_keys="$private_keys${private_keys:+
}$2" ;;
                    --user) user=$2 ;;
                    --timezone) timezone=$2 ;;
                    --ssh-port) ssh_port=$2 ;;
                    --skip) skip="$skip $2" ;;
                    --git-name) git_name=$2 ;;
                    --git-email) git_email=$2 ;;
                esac
                shift 2 ;;
            --add-private-ssh-key=*) fail "Put a space, not =, between --add-private-ssh-key and the file." ;;
            --ssh-allow-root-login) allow_root=1; shift ;;
            --ssh-allow-password-login) allow_password=1; shift ;;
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
            --node) node=1; shift ;;
            --pnpm) pnpm=1; node=1; shift ;;
            --pm2) pm2=1; node=1; shift ;;
            --cloudflared) cloudflared=1; shift ;;
            --latest-git) latest_git=1; shift ;;
            --zsh) zsh=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *)
                # The unknown option can then be a line of the key.
                [ "$mask_on" -eq 0 ] || fail "The value of --add-private-ssh-key is not a file."
                usage >&2; fail "Unknown option: $1" ;;
        esac
    done

    machine_start
    machine_root "on the Proxmox host"
    if [ "$machine_ok" -eq 1 ]; then
        machine_check "is this a Proxmox host"
        missing=
        for tool in pct pveam pvesm pvesh; do
            command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
        done
        if [ -z "$missing" ]; then
            machine_passed "this is a Proxmox host, with pct, pveam, pvesm and pvesh."
        else
            machine_failed "missing:$missing. Run this script on a Proxmox host."
        fi
    fi
    # The other checks need these tools.
    if [ "$machine_ok" -eq 1 ]; then
        machine_check "which Ubuntu templates does Proxmox have"
        pveam update >/dev/null 2>&1 || warn "Could not update the template list. Using the list from before."
        available=$(pveam available --section system | awk '{ print $2 }' | grep -E '^ubuntu-[0-9]+\.[0-9]+-standard_' || true)
        versions=$(printf '%s\n' "$available" | sed -E 's/^ubuntu-([0-9.]+)-.*/\1/' | sort -un)
        if [ -n "$available" ]; then
            machine_passed "Ubuntu templates: $(one_line "$versions")."
        else
            machine_failed "Proxmox lists no Ubuntu templates. Check that this host can reach the internet."
        fi
        machine_check "which storages can hold templates"
        template_storages=$(storages vztmpl)
        if [ -n "$template_storages" ]; then
            machine_passed "storages for templates: $(one_line "$template_storages")."
        else
            machine_failed "no active storage can hold container templates."
        fi
        machine_check "which storages can hold container disks"
        disk_storages=$(storages rootdir)
        if [ -n "$disk_storages" ]; then
            machine_passed "storages for container disks: $(one_line "$disk_storages")."
        else
            machine_failed "no active storage can hold container disks."
        fi
        machine_check "which network bridges are there"
        bridges=$(bridges_list)
        if [ -n "$bridges" ]; then
            machine_passed "network bridges: $(one_line "$bridges")."
        else
            machine_failed "this host has no network bridge."
        fi
    fi
    machine_end

    # The newest long-term version: an even year with .04.
    newest_lts=$(printf '%s\n' "$versions" | awk -F. '$1 % 2 == 0 && $2 == "04"' | tail -n 1)
    # A new random host name each run, such as ubuntu-k3f9x2ab.
    # Reads exactly 8 bytes: an endless tr </dev/urandom | head pipe can hang when SIGPIPE is ignored.
    default_hostname="ubuntu-$(od -An -N8 -tu1 /dev/urandom | awk '{ for (i = 1; i <= NF; i++) printf "%s", substr("abcdefghijklmnopqrstuvwxyz0123456789", $i % 36 + 1, 1) }')"
    host_timezone=$(timedatectl show --property=Timezone --value 2>/dev/null || true)

    # The options, before any question.
    check_given check_id "$id"
    check_given check_hostname "$hostname"
    check_given check_ubuntu "$ubuntu"
    check_given check_template_storage "$template_storage"
    check_given check_storage "$storage"
    check_given check_disk "$disk"
    check_given check_cores "$cores"
    check_given check_memory "$memory"
    check_given check_swap "$swap"
    check_given check_bridge "$bridge"
    check_given check_vlan "$vlan"
    check_given check_ip "$ip"
    check_given check_gateway "$gateway"
    check_given check_user "$user"
    check_given check_skip "${skip# }"
    check_given check_key_file "$key_file"
    private_keys_check "$private_keys"
    [ -z "$problem" ] || fail "$problem"
    check_given check_timezone "$timezone"
    check_given check_ssh_port "$ssh_port"
    check_given check_git_email "$git_email"
    check_given check_dns "$dns"
    check_given check_ports "$open_ports"
    check_given check_addresses "${never_ban# }"
    check_given check_time "$reboot_at"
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

    # Container questions.
    [ -n "$id" ] || { ask "Container ID" "$(pvesh get /cluster/nextid)" check_id; id=$answer; }
    [ -n "$hostname" ] || { ask "Host name" "$default_hostname" check_hostname; hostname=$answer; }
    [ -n "$ubuntu" ] || { choose "Ubuntu version" "$newest_lts" "$versions"; ubuntu=$answer; }
    [ -n "$template_storage" ] || { choose "Storage for the template" "$(pick_default "$template_storages" local)" "$template_storages"; template_storage=$answer; }
    [ -n "$storage" ] || { choose "Storage for the disk" "$(pick_default "$disk_storages" local-lvm)" "$disk_storages"; storage=$answer; }
    [ -n "$disk" ] || { ask "Disk size in GB" 8 check_disk; disk=$answer; }
    [ -n "$cores" ] || { ask "CPU cores" 2 check_cores; cores=$answer; }
    [ -n "$memory" ] || { ask "Memory in MB" 2048 check_memory; memory=$answer; }
    [ -n "$swap" ] || { ask "Swap in MB. 0 for none" 512 check_swap; swap=$answer; }
    [ -n "$bridge" ] || { choose "Network bridge" "$(pick_default "$bridges" vmbr0)" "$bridges"; bridge=$answer; }
    [ -n "$vlan" ] || { ask "VLAN tag. Leave empty for none" '' check_vlan; vlan=$answer; }
    [ -n "$ip" ] || { ask "IP address as <address>/<bits>, or dhcp" dhcp check_ip; ip=$answer; }
    [ "$ip" = dhcp ] || [ -n "$gateway" ] || { ask "Gateway address" '' check_gateway; gateway=$answer; }
    [ -n "$privileged" ] || { ask_yes "Make it a privileged container? Root inside is then root on this host" n; privileged=$answer; }
    [ -n "$onboot" ] || { ask_yes "Start it when Proxmox starts?" y; onboot=$answer; }

    # Setup questions. The steps come first, as the SSH keys, the SSH port and zsh depend on them.
    [ -n "$user" ] || { ask "User to create inside the container" '' check_user; user=$answer; }
    steps='' entries=''
    for step in $skippable; do
        ! skipped "$step" || continue
        steps="$steps $step"
        case $step in
            harden-ssh) text="Own SSH port, limits who can log in" ;;
            firewall) text="Blocks everything except SSH" ;;
            fail2ban) text="Bans repeated failed logins" ;;
            shell-profile) text="Bash settings" ;;
            login-messages) text="Warning banner and system summary" ;;
            quiet-messages) text="Hides the welcome text and apt news" ;;
            auto-updates) text="Installs updates every day" ;;
        esac
        entries="$entries$step $text
"
    done
    if [ -n "$entries" ]; then
        tick "Steps to run. Untick the ones to skip" "${steps# }" "${entries%?}" check_steps
        for step in $steps; do
            case " $answer " in *" $step "*) ;; *) skip="$skip $step" ;; esac
        done
    fi

    [ "$add_github" -eq 0 ] || [ -n "$github" ] || ask_keys github_fetch "GitHub name or address" check_github

    # Where the SSH keys come from, without what an option already set.
    entries=
    [ -n "$key_file" ] || entries="file A file with public keys on this host
"
    [ -n "$github" ] || entries="${entries}github A GitHub profile
"
    [ -n "$url" ] || entries="${entries}url A text file on the web
"
    [ -n "$add_febkosq8_ssh_keys" ] || entries="${entries}febkosq8 Febkosq8's own keys, for Febkosq8's servers
"
    if [ -n "$entries" ]; then
        while :; do
            tick "Public SSH keys that can log in as $user" '' "${entries%?}" check_sources
            for source in $answer; do
                case $source in
                    file) ask "File with SSH public keys. Leave empty for none" '' check_key_file; key_file=$answer ;;
                    github)
                        if [ -z "$github_user" ]; then
                            ask_keys github_fetch "GitHub name or address" check_github
                        else
                            # The account is known already, so only its keys need a yes.
                            github_fetch "$github_user"
                            if [ -n "$problem" ]; then
                                say ERROR "$problem" >&2
                            else
                                ask_yes "Add these keys of github.com/$github?" n
                                [ "$answer" -eq 1 ] || github='' github_keys=''
                            fi
                        fi ;;
                    url) ask_keys url_fetch "The https address of the keys. Whoever controls it decides who can log in" check_url ;;
                    febkosq8) add_febkosq8_ssh_keys=1 ;;
                esac
            done
            # Ticked, but then left empty.
            find_problem check_sources ''
            [ -n "$problem" ] || break
            say ERROR "$problem" >&2
        done
    fi
    add_febkosq8_ssh_keys=${add_febkosq8_ssh_keys:-0}
    github_user=${github_user:-$github}
    [ -n "$private_keys" ] || ask_private_keys "$user"
    private_shown=$(printf '%s\n' "${private_keys:-none}" | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }')
    [ -n "$passwordless" ] || { ask_yes "Let $user use sudo without a password?" n; passwordless=$answer; }
    [ -n "$timezone" ] || { ask "Time zone" "$host_timezone" check_timezone; timezone=$answer; }
    skipped harden-ssh || [ -n "$ssh_port" ] || { ask "SSH port" 22 check_ssh_port; ssh_port=$answer; }
    if ! skipped harden-ssh; then
        [ -n "$allow_password" ] || { ask_yes "Allow SSH logins with a password? Anyone who can reach the port can then try passwords" n; allow_password=$answer; }
        # With only Febkosq8's keys, root has no key to log in with.
        [ -n "$allow_root" ] || [ -z "$key_file$github$url" ] || { ask_yes "Let root log in over SSH?" n; allow_root=$answer; }
    fi
    allow_root=${allow_root:-0} allow_password=${allow_password:-0}
    root_login=no password_login=no
    [ "$allow_root" -eq 0 ] || root_login='with a key'
    if [ "$allow_password" -eq 1 ]; then
        password_login=yes
        [ "$allow_root" -eq 0 ] || root_login='with a key or a password'
    fi
    ! skipped harden-ssh || root_login=unchanged password_login=unchanged

    entries=
    [ -n "$tailscale" ] || entries="tailscale Private network. Waits for you to sign in
"
    [ -n "$docker" ] || entries="${entries}docker Runs other containers
"
    [ -n "$node" ] || entries="${entries}node Node.js
"
    [ -n "$pnpm" ] || entries="${entries}pnpm Package manager. Also installs Node.js
"
    [ -n "$pm2" ] || entries="${entries}pm2 Keeps Node.js apps running. Also installs Node.js
"
    [ -n "$cloudflared" ] || entries="${entries}cloudflared Cloudflare Tunnel program
"
    [ -n "$latest_git" ] || entries="${entries}latest-git Newer Git than Ubuntu has
"
    [ -n "$zsh" ] || skipped shell-profile || entries="${entries}zsh The default shell of $user
"
    if [ -n "$entries" ]; then
        tick "Extras to install" '' "${entries%?}" check_anything
        for extra in $answer; do
            case $extra in
                tailscale) tailscale=1 ;;
                docker) docker=1 ;;
                node) node=1 ;;
                pnpm) pnpm=1 node=1 ;;
                pm2) pm2=1 node=1 ;;
                cloudflared) cloudflared=1 ;;
                latest-git) latest_git=1 ;;
                zsh) zsh=1 ;;
            esac
        done
    fi
    tailscale=${tailscale:-0} docker=${docker:-0} node=${node:-0} pnpm=${pnpm:-0} pm2=${pm2:-0}
    cloudflared=${cloudflared:-0} latest_git=${latest_git:-0} zsh=${zsh:-0}
    [ "$docker" -eq 0 ] || [ -n "$docker_no_sudo" ] || { ask_yes "Let $user run Docker without sudo? This gives them root power" n; docker_no_sudo=$answer; }
    docker_no_sudo=${docker_no_sudo:-0}
    # The GitHub account fills in what no option gave.
    if [ -n "$github_user" ] && { [ -z "$git_name" ] || [ -z "$git_email" ]; }; then
        github_profile "$github_user"
        if [ -n "$problem" ]; then
            warn "$problem"
        else
            profile_name=${git_name:-$profile_name} profile_email=${git_email:-$profile_email}
            ask_yes "Set up Git as $profile_name <$profile_email>, from GitHub?" y
            [ "$answer" -eq 0 ] || git_name=$profile_name git_email=$profile_email
        fi
    fi
    [ -n "$git_name" ] || { ask "Name for Git commits. Leave empty to skip Git" '' check_git_name; git_name=$answer; }
    [ -z "$git_name" ] || [ -n "$git_email" ] || { ask "Email for Git commits" '' check_git_email; git_email=$answer; }
    [ -z "$git_name" ] || [ -z "$private_keys" ] || [ -n "$github_ssh" ] || { ask_yes "Use SSH for every GitHub address?" n; github_ssh=$answer; }
    github_ssh=${github_ssh:-0}
    check_unused

    template=$(printf '%s\n' "$available" | grep -F "ubuntu-$ubuntu-standard_" | sort -V | tail -n 1)
    features=nesting=1
    if [ "$docker" -eq 1 ] && [ "$privileged" -eq 0 ]; then
        features="$features,keyctl=1"
    fi
    net="name=eth0,bridge=$bridge,ip=$ip${gateway:+,gw=$gateway}${vlan:+,tag=$vlan}"
    # In the order the steps run.
    extras=
    [ "$latest_git" -eq 0 ] || extras="$extras latest-git"
    [ -z "$git_name" ] || extras="$extras git"
    [ "$tailscale" -eq 0 ] || extras="$extras tailscale"
    [ "$zsh" -eq 0 ] || extras="$extras zsh"
    [ "$docker" -eq 0 ] || extras="$extras docker"
    [ "$node" -eq 0 ] || extras="$extras node"
    [ "$pnpm" -eq 0 ] || extras="$extras pnpm"
    [ "$pm2" -eq 0 ] || extras="$extras pm2"
    [ "$cloudflared" -eq 0 ] || extras="$extras cloudflared"
    git_as="${git_name:+$git_name <$git_email>}"
    ssh_keys=$key_file
    [ -z "$github" ] || ssh_keys="$ssh_keys${ssh_keys:+, }github.com/$github ($(printf '%s\n' "$github_keys" | grep -c .))"
    [ -z "$url" ] || ssh_keys="$ssh_keys${ssh_keys:+, }$url ($(printf '%s\n' "$url_keys" | grep -c .))"
    [ "$add_febkosq8_ssh_keys" -eq 0 ] || ssh_keys="$ssh_keys${ssh_keys:+, }Febkosq8"

    printf '\n'
    printf '  %-16s %s\n' 'Container ID' "$id" 'Host name' "$hostname" 'Template' "$template_storage:vztmpl/$template" \
        'Disk' "$storage, ${disk} GB" 'CPU and memory' "$cores cores, $memory MB, swap $swap MB" \
        'Network' "$net" 'Privileged' "$( [ "$privileged" -eq 1 ] && echo yes || echo no)" \
        'Start on boot' "$( [ "$onboot" -eq 1 ] && echo yes || echo no)" 'User' "$user" \
        'Public SSH keys' "${ssh_keys:-none}" 'Private SSH keys' "$private_shown" 'Git' "${git_as:-not set up}" \
        'Sudo password' "$( [ "$passwordless" -eq 1 ] && echo 'not needed' || echo needed)" \
        'Time zone' "${timezone:-unchanged}" 'SSH port' "${ssh_port:-unchanged}" \
        'Root login' "$root_login" 'Password login' "$password_login"
    given_rows summary_row
    summary_row 'Skipped steps' "${skip# }"
    summary_row Extras "${extras# }"
    printf '\n'
    if can_ask; then
        ask_yes "Create the container?" y
        [ "$answer" -eq 1 ] || fail "Stopped. Nothing was created."
    fi

    work_dir=$(mktemp -d)
    temp_sudo_added=0
    temp_key_added=0
    user_state=
    steps_done=
    address=
    [ "$ip" = dhcp ] || address=${ip%/*}
    # The start time, as in the state file's name. Such as 25-Dec-2026 17:05:04 UTC.
    made=${state_file##*/"$state_script"-}
    made=$(printf '%s\n' "${made:-$(state_stamp)}" | sed 's/\.log$//; s/_/ /g; s/-\([0-9][0-9]\)-\([0-9][0-9]\) UTC$/:\1:\2 UTC/')
    # 1 from when the container exists until the setup is done, so the note is only ever set on the new container.
    unfinished=0
    trap 'state_rc=$?; cleanup; [ "$unfinished" -eq 0 ] || write_note stopped; rm -rf "$work_dir"; state_end "$state_rc"' 0

    mkdir "$work_dir/private"
    private_keys_read "$private_keys" "$work_dir/private"
    [ -z "$problem" ] || fail "$problem"

    if pveam list "$template_storage" | awk '{ print $1 }' | grep -Fxq "$template_storage:vztmpl/$template"; then
        log "Template $template is already downloaded."
    else
        log "Downloading $template."
        pveam download "$template_storage" "$template" || fail "Could not download $template."
    fi

    log "Creating container $id."
    set -- pct create "$id" "$template_storage:vztmpl/$template" --hostname "$hostname" --ostype ubuntu \
        --cores "$cores" --memory "$memory" --swap "$swap" --rootfs "$storage:$disk" --net0 "$net" \
        --unprivileged "$((1 - privileged))" --features "$features" --onboot "$onboot" ${dns:+--nameserver "$dns"}
    if [ -n "$key_file$github$url" ]; then
        # Proxmox takes one file, and refuses one with comment lines. A key from several places goes in once.
        : >"$work_dir/keys"
        [ -z "$key_file" ] || grep -Ev '^[[:space:]]*(#|$)' "$key_file" >"$work_dir/keys"
        [ -z "$github" ] || keys_new "$github_keys" "$work_dir/keys" >>"$work_dir/keys"
        [ -z "$url" ] || keys_new "$url_keys" "$work_dir/keys" >>"$work_dir/keys"
        set -- "$@" --ssh-public-keys "$work_dir/keys"
    fi
    # With a umask of 077, Proxmox makes the container's /etc unreadable to its network service.
    (umask 022 && "$@") || fail "Proxmox did not create the container."
    step='container start'
    unfinished=1
    write_note running
    if [ "$tailscale" -eq 1 ]; then
        # Tailscale needs the tunnel device. Proxmox 8.1 and newer can pass it through.
        pct set "$id" --dev0 /dev/net/tun ||
            fail "Could not give the container /dev/net/tun. Proxmox 8.1 or newer is needed. Container $id was kept."
    fi
    pct start "$id" || fail "Container $id did not start."

    log "Waiting for the network."
    step=network
    tries=0
    until in_container getent hosts raw.githubusercontent.com >/dev/null 2>&1; do
        tries=$((tries + 1))
        [ "$tries" -lt 60 ] || fail "Container $id has no working network or DNS. Check the bridge, VLAN and address."
        sleep 2
    done
    address=$(in_container hostname -I 2>/dev/null | awk '{ print $1 }' || true)
    step='curl install'
    # shellcheck disable=SC2016 # The container's shell expands these.
    in_container sh -c 'command -v curl >/dev/null 2>&1 || { apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y curl ca-certificates; }' ||
        fail "Could not install curl inside the container."

    # The README gives the reason for this order.
    root_step base-system.sh --defaults ${timezone:+--timezone "$timezone"}
    [ "$latest_git" -eq 0 ] || root_step ubuntu/latest-git.sh
    set -- --defaults --user "$user"
    [ -z "$key_file$github$url" ] || set -- "$@" --add-user-public-ssh-keys root
    [ "$add_febkosq8_ssh_keys" -eq 0 ] || set -- "$@" --add-febkosq8-public-ssh-keys
    [ "$passwordless" -eq 0 ] || set -- "$@" --passwordless-sudo
    if [ -n "$private_keys" ]; then
        # Only root can enter the folder, so no one else can read a key while Proxmox writes it.
        step='private key copy'
        temp_key_added=1
        in_container mkdir -m 700 "$temp_key_dir" || fail "Could not make a folder for the private SSH keys in container $id. The container was kept."
        for key_part in "$work_dir"/private/id_*; do
            key_target=$temp_key_dir/${key_part##*/}
            pct push "$id" "$key_part/key" "$key_target" --perms 0600 &&
                { [ ! -s "$key_part/pub" ] || pct push "$id" "$key_part/pub" "$key_target.pub" --perms 0600; } ||
                fail "Could not copy a private SSH key into container $id. The container was kept."
            set -- "$@" --add-private-ssh-key "$key_target"
        done
        rm -rf "$work_dir/private"
    fi
    root_step create-user.sh "$@"
    cleanup
    user_home=$(in_container getent passwd "$user" | cut -d: -f6)
    [ -n "$user_home" ] || fail "Could not find the home folder of $user."
    if [ -n "$git_name" ]; then
        set -- --defaults --git-name "$git_name" --git-email "$git_email"
        [ "$github_ssh" -eq 0 ] || set -- "$@" --git-use-github-ssh
        user_step git.sh "$@"
    fi
    [ "$tailscale" -eq 0 ] || root_step tailscale.sh --defaults
    if ! skipped harden-ssh; then
        set -- --defaults --ssh-port "$ssh_port" --user "$user"
        [ "$allow_root" -eq 0 ] || set -- "$@" --ssh-allow-root-login
        [ "$allow_password" -eq 0 ] || set -- "$@" --ssh-allow-password-login
        root_step harden-ssh.sh "$@"
    fi
    skipped firewall || root_step firewall.sh --defaults ${open_ports:+--firewall-allow-ports "$open_ports"}
    if ! skipped fail2ban; then
        set -- --defaults
        for value in $never_ban; do set -- "$@" --fail2ban-never-ban "$value"; done
        root_step fail2ban.sh "$@"
    fi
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
    skipped login-messages || root_step login-messages.sh
    skipped quiet-messages || root_step ubuntu/quiet-messages.sh
    skipped auto-updates || root_step ubuntu/auto-updates.sh --defaults ${reboot_at:+--auto-updates-reboot-at "$reboot_at"}
    step='user password'

    needs=
    [ "$passwordless" -eq 1 ] || needs=sudo
    [ "$allow_password" -eq 0 ] || needs="${needs:+$needs and }password logins"
    if [ -n "$needs" ]; then
        if ( : </dev/tty ) 2>/dev/null; then
            log "Choose a password for $user. It is needed for $needs."
            state_flush
            pct exec "$id" -- passwd "$user" </dev/tty || warn "The password was not set. Run: pct exec $id -- passwd $user"
        else
            warn "User $user has no password, so $needs will not work yet. Run: pct exec $id -- passwd $user"
        fi
    fi
    [ "$allow_root$allow_password" != 11 ] || log "Root has no password yet. To let root log in with one, run: pct exec $id -- passwd root"

    address=$(in_container hostname -I 2>/dev/null | awk '{ print $1 }' || true)
    unfinished=0
    write_note finished
    success "Container $id is ready at ${address:-an unknown address}."
    log "Open a shell from this host: pct enter $id"
    skipped harden-ssh || log "Log in over SSH: ssh -p $ssh_port $user@${address:-<address>}"
    [ "$state_off" -eq 1 ] || log "State files of the steps, inside the container: ${state_given_dir:-$root_state}${user_state:+ and $user_state}"
}

main "$@"
