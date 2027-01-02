#!/bin/sh
# Installs cloudflared, the Cloudflare Tunnel program. It does not create or start a tunnel.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/cloudflared.sh | sudo sh -s -- [--uninstall] [--delete-data] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.6.1'
title='Cloudflare Tunnel setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs cloudflared, the Cloudflare Tunnel program. It does not create or start a tunnel.'
usage='cloudflared.sh [--uninstall] [--delete-data] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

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

# Deletes the sign-in and the settings of the tunnels.
delete_cloudflared_data() {
    delete_data_folder /etc/cloudflared
    delete_data_folder "$(home_of root)/.cloudflared"
    [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ] || return 0
    delete_data_folder "$(home_of "$SUDO_USER")/.cloudflared" "$SUDO_USER"
}

# Removes cloudflared and its package source, and its data when that must go too.
uninstall() {
    if [ -n "$delete_data" ]; then
        from_flag "Keep the sign-in and the tunnel settings of cloudflared" --delete-data no
    elif [ -n "${FEBKOSQ8_SETUP_STEPS:-}" ]; then
        # setup-machine.sh has asked it already, and gives the option after a no.
        delete_data=0
    else
        ask_delete_data cloudflared "$HOME"
    fi
    # The user can have made this service with "cloudflared service install".
    if systemctl cat cloudflared.service >/dev/null 2>&1; then
        run cloudflared service uninstall </dev/null || stop_service cloudflared.service
    fi
    remove_packages cloudflared
    check_gone cloudflared cloudflared
    save_own /etc/apt/sources.list.d/cloudflared.list
    save_own /etc/yum.repos.d/cloudflared.repo
    run rm -f /etc/apt/sources.list.d/cloudflared.list /usr/share/keyrings/cloudflare-main.gpg /etc/yum.repos.d/cloudflared.repo
    data_left=$(data_folders cloudflared "$HOME" | paste -sd ' ' -)
    if [ "$delete_data" -eq 1 ]; then
        delete_cloudflared_data
    elif [ -n "$data_left" ]; then
        log "The sign-in and the tunnel settings are still here: '$data_left'."
    fi
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    uninstall=0
    delete_data=
    while [ $# -gt 0 ]; do
        case $1 in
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
    machine_packages "this script supports apt, dnf and pacman. None of them was found." apt-get dnf pacman
    machine_end
    [ "$uninstall" -eq 0 ] || { uninstall; return 0; }

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0

    debug "Path of cloudflared before this: $(quoted "$(command -v cloudflared)")."
    if command -v apt-get >/dev/null 2>&1; then
        run curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o "$work_dir/key" || fail "Could not download the Cloudflare signing key."
        run install -D -m 644 "$work_dir/key" /usr/share/keyrings/cloudflare-main.gpg
        save_own /etc/apt/sources.list.d/cloudflared.list
        show_write /etc/apt/sources.list.d/cloudflared.list
        cat > /etc/apt/sources.list.d/cloudflared.list <<EOF
$(fus_header 'Cloudflare package source')
deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main
EOF
    elif command -v dnf >/dev/null 2>&1; then
        run curl -fsSL https://pkg.cloudflare.com/cloudflared.repo -o "$work_dir/repo" || fail "Could not download the Cloudflare package source."
        cat > "$work_dir/marked" <<EOF
$(fus_header 'Cloudflare package source')
$(cat "$work_dir/repo")
EOF
        save_own /etc/yum.repos.d/cloudflared.repo
        run install -m 644 "$work_dir/marked" /etc/yum.repos.d/cloudflared.repo
    fi
    install_packages cloudflared
    success "Installed: $(cloudflared --version)"
    # The end of proxmox-container.sh shows this too.
    warn_alone "To sign in, run: cloudflared tunnel login"
}

main "$@"
