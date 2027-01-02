#!/bin/sh
# Sets up a VS Code Tunnel for the current user, so this computer opens in VS Code or a browser from anywhere. It installs only
# Microsoft's small tunnel program, not the editor.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/vscode-tunnel.sh | sh -s -- [--vscode-tunnel-sign-in-later] [--uninstall] [--delete-data] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='2.2.1'
title='VS Code Tunnel setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Sets up a VS Code Tunnel for the current user, so this computer opens in VS Code or a browser from anywhere.'
usage='vscode-tunnel.sh [--vscode-tunnel-sign-in-later] [--uninstall] [--delete-data] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

# The program itself makes the service, with this name.
service=code-tunnel.service

# The name in the log lines and of the state file.
state_script='vscode-tunnel'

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

# Usage: release_field NAME. Prints a field of Microsoft's answer about the newest version, or nothing.
release_field() {
    sed -n 's/.*"'"$1"'":"\([^"]*\)".*/\1/p' "$work_dir/release"
}

# Downloads the newest program to $code_path. The user owns it, so its own updates need no root.
install_program() {
    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0
    # The build named alpine needs no library of the system, so it runs on every Linux.
    log "Downloading Microsoft's program for tunnels."
    run curl -fsSL --proto '=https' "https://update.code.visualstudio.com/api/update/cli-alpine-$processor/stable/latest" -o "$work_dir/release" ||
        fail "Could not ask Microsoft for the newest version."
    program_url=$(release_field url)
    program_sum=$(release_field sha256hash)
    debug "Newest version: $(quoted "$(release_field productVersion)"). SHA-256: $(quoted "$program_sum")."
    case $program_url in https://*) ;; *) fail "Microsoft's answer has no address for the download." ;; esac
    run curl -fsSL --proto '=https' "$program_url" -o "$work_dir/code.tar.gz" || fail "Could not download the program."
    printf '%s  %s\n' "$program_sum" "$work_dir/code.tar.gz" >"$work_dir/sum"
    sha256sum -c "$work_dir/sum" >/dev/null 2>&1 ||
        fail "The download does not match Microsoft's SHA-256 checksum, so it was not installed."
    debug "The download matches its checksum."
    run tar -xzf "$work_dir/code.tar.gz" -C "$work_dir" code
    run mkdir -p "${code_path%/*}"
    run install -m 755 "$work_dir/code" "$code_path"
    program_version=$("$code_path" --version 2>/dev/null </dev/null) || fail "'$code_path' does not run on this system."
    success "Installed '$program_version' as '$code_path'."
}

# Gets the user's part of systemd ready. It holds the service, and lingering starts it with the computer, before any login.
prepare_service() {
    if command -v apt-get >/dev/null 2>&1 && ! dpkg -s dbus-user-session >/dev/null 2>&1; then
        log "Installing 'dbus-user-session', as the program needs it to make the service."
        install_packages dbus-user-session || fail "Could not install 'dbus-user-session'."
    fi
    if [ -e "/var/lib/systemd/linger/$user" ]; then
        debug "The services of '$user' start with this computer already."
    else
        run sudo loginctl enable-linger "$user" || fail "Could not let the services of '$user' start with this computer."
    fi
    if [ -e "$XDG_RUNTIME_DIR/bus" ]; then
        debug "'$user' has a D-Bus session already."
        return 0
    fi
    # This waits until it runs, and enable-linger does not.
    run sudo systemctl start "user@$user_id.service" || fail "Could not start the systemd session of '$user'."
    # A session from before the package was there does not know its socket yet.
    [ -e "$XDG_RUNTIME_DIR/bus" ] || { run systemctl --user daemon-reload && run systemctl --user start dbus.socket; } || :
}

# Usage: on_tty COMMAND... Shows a command that the user works with, and runs it. The program only asks when it has the terminal itself,
# so what it prints, such as the sign-in code, is not in the state file.
on_tty() {
    show_command "$@"
    on_terminal "$@"
}

# Deletes the folder with the settings of the program. One that VSCODE_CLI_DATA_DIR names can have other files in it too, so then it only goes
# when it has nothing but what the program makes.
delete_settings() {
    if [ -n "${VSCODE_CLI_DATA_DIR:-}" ] && [ -d "$data_path" ]; then
        tunnel_files='servers|cli|serve-web|code-tunnel\.service|tunnel-service\.log|agent-host.*|(tunnel|forwarding)-[a-z]+\.lock'
        tunnel_files="$tunnel_files|(code_tunnel|port_forwarding_tunnel|license_consent|token(-[a-z-]+)?)\\.json"
        # shellcheck disable=SC2010 # A name with odd characters is not in this list, so it counts as another file.
        other_files=$(ls -A "$data_path" | grep -Evx -e "$tunnel_files") || :
        if [ -n "$other_files" ]; then
            warn "'$data_path' stays, as it has files that are not from the tunnel: $(quoted "$other_files"). Look at it, and delete the rest yourself."
            return 0
        fi
        # The full path, as the check for something mounted in it needs that. A link stays as it is, so that it is not deleted.
        data_path=${data_path%/}
        [ -L "$data_path" ] || data_path=$(CDPATH='' cd -P -- "$data_path" && pwd -P)
    fi
    delete_data_folder "$data_path"
}

# Stops the tunnel, signs out, and removes the service and the program. Other services of the user can still start with this computer.
uninstall() {
    if [ -n "$delete_data" ]; then
        from_flag "Keep the settings of VS Code Tunnel" --delete-data no
    elif [ -n "${FEBKOSQ8_SETUP_STEPS:-}" ]; then
        # setup-machine.sh has asked it already, and gives the option after a no.
        delete_data=0
    else
        ask_delete_data vscode-tunnel "$HOME"
    fi
    service_file=$HOME/.config/systemd/user/$service
    if [ -e "$service_file" ]; then
        run systemctl --user disable --now "$service" || warn "Could not stop the tunnel. It ends when this computer restarts."
        run rm -f "$service_file"
        run systemctl --user daemon-reload || debug "systemd reads its files again at the next login."
    else
        debug "There is no '$service_file'."
    fi
    if [ -e "$code_path" ]; then
        run "$code_path" tunnel user logout </dev/null || warn "Could not sign out. The sign-in can still be in '$data_path'."
        run rm -f "$code_path"
    else
        debug "There is no '$code_path'."
    fi
    success "The tunnel of '$user' is removed."
    if [ "$delete_data" -eq 1 ]; then
        delete_settings
    elif [ -d "$data_path" ]; then
        log "Its settings are still in '$data_path'."
    fi
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    uninstall=0
    delete_data=
    later=0
    while [ $# -gt 0 ]; do
        case $1 in
            --uninstall) uninstall=1; shift ;;
            --delete-data) delete_data=1; shift ;;
            --defaults) defaults=1; shift ;;
            --vscode-tunnel-sign-in-later) later=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done
    [ -z "$delete_data" ] || [ "$uninstall" -eq 1 ] || fail "--delete-data needs --uninstall."

    machine_start
    machine_no_sudo "sets up the tunnel for your own user"
    machine_check "is this a normal user"
    user=$(id -un) user_id=$(id -u)
    if [ "$user_id" -ne 0 ]; then
        machine_passed "running as '$user'."
    else
        machine_failed "running as root, and the tunnel would then give root to whoever opens it. Run this script as a normal user."
    fi
    machine_check "is there a program for this processor"
    processor=$(uname -m)
    case $processor in
        x86_64) processor=x64; machine_passed "the processor is x64." ;;
        aarch64|arm64) processor=arm64; machine_passed "the processor is arm64." ;;
        *) machine_failed "Microsoft has no program for the processor '$processor' that this script can install." ;;
    esac
    machine_end

    code_path=$HOME/.local/bin/code
    # Where the program keeps its settings and the sign-in. data_folders in questions.sh has the same.
    data_path=${VSCODE_CLI_DATA_DIR:-$HOME/.vscode/cli}
    debug "Settings folder of the program: '$data_path'."
    # Set here, as sudo, su and runuser can leave them out or give those of another user.
    export XDG_RUNTIME_DIR="/run/user/$user_id"
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
    # A keyring is locked after a restart until someone logs in, and the service could not read the sign-in.
    export VSCODE_CLI_USE_FILE_KEYCHAIN=1
    [ "$uninstall" -eq 0 ] || { uninstall; return 0; }
    # Microsoft allows up to 20 characters. proxmox-container.sh makes the same name.
    tunnel_name=$(uname -n | cut -d . -f 1 | cut -c 1-20 | tr '[:upper:]' '[:lower:]')
    # The program keeps the tunnel of now in this file, as {"name":"...","id":"...","cluster":"..."}. Another name would rename it.
    tunnel_file=$data_path/code_tunnel.json
    name_now=$(sed -n 's/.*"name" *: *"\([^"]*\)".*/\1/p' "$tunnel_file" 2>/dev/null | head -n 1) || :
    if printf '%s\n' "$name_now" | grep -Eq '^[A-Za-z0-9_][A-Za-z0-9_-]{0,19}$'; then
        tunnel_name=$name_now
        debug "Name of the tunnel: '$tunnel_name', from the tunnel of now in '$tunnel_file'."
    else
        debug "Name of the tunnel: '$tunnel_name', from the host name '$(uname -n)'. '$tunnel_file' has no name that can be used."
    fi

    show_read systemctl --user is-active --quiet "$service"
    if systemctl --user is-active --quiet "$service" 2>/dev/null; then
        success "The tunnel of '$user' already runs, so nothing was changed."
        return 0
    fi
    if [ "$later" -eq 0 ] && ! can_ask; then
        later=1
        log "There is no terminal to sign in with, so this only installs the program."
    fi

    install_program
    prepare_service

    if [ "$later" -eq 1 ]; then
        # The to-do list of proxmox-container.sh has these two commands too.
        warn_alone "The tunnel is not set up yet. To do that later, run as '$user': VSCODE_CLI_USE_FILE_KEYCHAIN=1 $code_path tunnel user login && $code_path tunnel service install --name $tunnel_name"
        return 0
    fi
    [ -e "$XDG_RUNTIME_DIR/bus" ] ||
        fail "'$user' has no D-Bus session, and the service needs one. Restart this computer, then run this script again."

    show_read "$code_path" tunnel user show
    if "$code_path" tunnel user show >/dev/null 2>&1 </dev/null; then
        log "Already signed in."
    else
        warn "Choose Microsoft or GitHub below. Then open the link and type the code to sign in."
        on_tty "$code_path" tunnel user login || fail "The sign-in did not work. Run this script again."
    fi
    warn "Microsoft may ask you to accept its licence below."
    on_tty "$code_path" tunnel service install --name "$tunnel_name" || fail "The tunnel was not set up. Run this script again."
    success "The tunnel runs, and starts with this computer. Open it at: https://vscode.dev/tunnel/$tunnel_name"
}

main "$@"
