#!/bin/sh
# Installs cloudflared, the Cloudflare Tunnel program. It does not create or start a tunnel.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/cloudflared.sh | sudo sh -s -- [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.4.3'
title='Cloudflare Tunnel setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs cloudflared, the Cloudflare Tunnel program. It does not create or start a tunnel.'
usage='cloudflared.sh [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

# The name in the log lines and of the state file.
state_script='cloudflared'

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
    machine_packages "this script supports apt, dnf and pacman. None of them was found." apt-get dnf pacman
    machine_end

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0

    debug "Path of cloudflared before this: $(quoted "$(command -v cloudflared)")."
    if command -v apt-get >/dev/null 2>&1; then
        debug "Package manager: apt-get."
        run curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o "$work_dir/key" || fail "Could not download the Cloudflare signing key."
        run install -D -m 644 "$work_dir/key" /usr/share/keyrings/cloudflare-main.gpg
        show_write /etc/apt/sources.list.d/cloudflared.list
        echo 'deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main' \
            > /etc/apt/sources.list.d/cloudflared.list
        run env DEBIAN_FRONTEND=noninteractive apt-get update </dev/null
        run env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 install -y cloudflared </dev/null
    elif command -v dnf >/dev/null 2>&1; then
        debug "Package manager: dnf."
        run curl -fsSL https://pkg.cloudflare.com/cloudflared.repo -o "$work_dir/repo" || fail "Could not download the Cloudflare package source."
        run install -m 644 "$work_dir/repo" /etc/yum.repos.d/cloudflared.repo
        run dnf install -y cloudflared </dev/null
    else
        debug "Package manager: pacman."
        run pacman -S --needed --noconfirm cloudflared </dev/null
    fi
    success "Installed: $(cloudflared --version)"
    # The end of ubuntu-container.sh shows this too.
    warn_alone "To sign in, run: cloudflared tunnel login"
}

main "$@"
