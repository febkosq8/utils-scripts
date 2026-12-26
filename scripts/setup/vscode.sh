#!/bin/sh
# Installs Visual Studio Code from Microsoft's package source, or its open source build on Arch.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/vscode.sh | sudo sh -s -- [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.5.2'
title='VS Code setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs Visual Studio Code from Microsoft'\''s package source, or its open source build on Arch.'
usage='vscode.sh [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

key_url='https://packages.microsoft.com/keys/microsoft.asc'

# The name in the log lines and of the state file.
state_script='vscode'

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

    debug "Path of VS Code before this: $(quoted "$(command -v code)")."
    if command -v apt-get >/dev/null 2>&1; then
        debug "Package manager: apt-get."
        work_dir=$(mktemp -d)
        trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0
        run curl -fsSL "$key_url" -o "$work_dir/key.asc" || fail "Could not download the Microsoft signing key."
        run install -D -m 644 "$work_dir/key.asc" /usr/share/keyrings/microsoft.asc
        show_write /etc/apt/sources.list.d/vscode.sources
        cat > /etc/apt/sources.list.d/vscode.sources <<EOF
Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Architectures: amd64,arm64,armhf
Signed-By: /usr/share/keyrings/microsoft.asc
EOF
        # Stops the package from adding the same source a second time.
        say RUN "echo 'code code/add-microsoft-repo boolean false' | debconf-set-selections"
        echo 'code code/add-microsoft-repo boolean false' | debconf-set-selections
        run env DEBIAN_FRONTEND=noninteractive apt-get update </dev/null
        run env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 install -y code </dev/null
    elif command -v pacman >/dev/null 2>&1; then
        debug "Package manager: pacman."
        log "This is the open source build of VS Code from Arch's own packages. It leaves out Microsoft's own parts."
        run pacman -S --needed --noconfirm code </dev/null
        return 0
    else
        debug "Package manager: dnf."
        show_write /etc/yum.repos.d/vscode.repo
        cat > /etc/yum.repos.d/vscode.repo <<EOF
[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
gpgcheck=1
gpgkey=$key_url
EOF
        run dnf install -y code </dev/null
    fi
    warn "To reach this computer from a browser, run as your own user: code tunnel"
}

main "$@"
