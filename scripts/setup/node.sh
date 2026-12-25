#!/bin/sh
# Installs nvm and Node.js for the current user, and pnpm or PM2 when asked. A marked block in .bashrc and .zshrc loads them.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/node.sh | sh -s -- [--node-version <nodeVersion>] [--pnpm] [--pm2] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.3.0'
title='Node.js setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs nvm and Node.js for the current user, and pnpm or PM2 when asked. A marked block in .bashrc and .zshrc loads them.'
usage='node.sh [--node-version <nodeVersion>] [--pnpm] [--pm2] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

nvm_version=v0.42.0

# The name in the log lines and of the state file.
state_script='node'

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

# nvm only works inside bash.
with_nvm() {
    bash -c '. "$NVM_DIR/nvm.sh" --no-use && "$@"' bash "$@" </dev/null
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    node_version=
    pnpm=
    pm2=
    while [ $# -gt 0 ]; do
        case $1 in
            --node-version) [ $# -ge 2 ] || fail "--node-version needs a value."; node_version=$2; shift 2 ;;
            --pnpm) pnpm=1; shift ;;
            --pm2) pm2=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: $1. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_no_sudo "installs for your own user"
    machine_check "is bash installed"
    if command -v bash >/dev/null 2>&1; then machine_passed "bash is installed."; else machine_failed "nvm needs bash. Install it first."; fi
    machine_end

    check_given check_version "$node_version"
    [ -n "$node_version" ] || { ask "Node.js version. lts/* is the newest long-term version" 'lts/*' check_version; node_version=$answer; }
    [ -n "$pnpm" ] || { ask_yes "Also install pnpm?" n; pnpm=$answer; }
    [ -n "$pm2" ] || { ask_yes "Also install PM2 and start it at boot?" n; pm2=$answer; }
    debug "Node.js version: $node_version. pnpm: $pnpm. PM2: $pm2."

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0

    export NVM_DIR="$HOME/.nvm"
    if [ -s "$NVM_DIR/nvm.sh" ]; then
        log "nvm is already installed."
    else
        log "Installing nvm $nvm_version."
        curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/$nvm_version/install.sh" -o "$work_dir/nvm.sh" ||
            fail "Could not download the nvm installer."
        mkdir -p "$NVM_DIR"
        # Downloads files instead of using git, so it also works when git sends GitHub traffic over SSH.
        # PROFILE=/dev/null stops it adding lines to your shell files. The marked block below loads nvm.
        METHOD=script PROFILE=/dev/null bash "$work_dir/nvm.sh" </dev/null
    fi

    log "Installing Node.js $node_version."
    with_nvm nvm install "$node_version"
    with_nvm nvm alias default "$node_version"
    node_bin=$(with_nvm nvm which default)
    node_bin=${node_bin%/*}
    debug "Node.js folder: $node_bin."

    if [ "$pnpm" -eq 1 ]; then
        log "Installing pnpm."
        # npm installs it beside node. The pnpm installer would add its own lines to your shell files.
        PATH="$node_bin:$PATH" npm install -g pnpm </dev/null
    fi

    if [ "$pm2" -eq 1 ]; then
        log "Installing PM2 and starting it at boot."
        PATH="$node_bin:$PATH" npm install -g pm2 </dev/null
        sudo env PATH="$node_bin:$PATH" "$node_bin/pm2" startup systemd -u "$(id -un)" --hp "$HOME" </dev/null
        warn "After you start your apps, run: pm2 save"
    fi

    cat > "$work_dir/block" <<'EOF'
# <--Febkosq8 node - start-->
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"
[ -s "$NVM_DIR/bash_completion" ] && . "$NVM_DIR/bash_completion"
export PNPM_HOME="$HOME/.local/share/pnpm"
case ":$PATH:" in
  *":$PNPM_HOME/bin:"*) ;;
  *) export PATH="$PNPM_HOME/bin:$PATH" ;;
esac
# <--Febkosq8 node - end-->
EOF
    update_block "$HOME/.bashrc" "$work_dir/block" node
    if [ -f "$HOME/.zshrc" ] || command -v zsh >/dev/null 2>&1; then
        update_block "$HOME/.zshrc" "$work_dir/block" node
    fi

    if [ -f "$HOME/.bash_profile" ] && ! grep -q 'bashrc' "$HOME/.bash_profile"; then
        warn "$HOME/.bash_profile does not load .bashrc, so node may be missing after login."
    fi
    warn "Open a new terminal to use Node.js $("$node_bin/node" --version)."
}

main "$@"
