#!/bin/sh
# Adds Febkosq8's shell settings to a marked block in the current user's .bashrc, and to .zshrc when asked.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/shell-profile.sh | sh -s -- [--zsh] [--default-zsh] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.7.0'
title='Shell profile setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Adds Febkosq8'\''s shell settings to a marked block in the current user'\''s .bashrc, and to .zshrc when asked.'
usage='shell-profile.sh [--zsh] [--default-zsh] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

files_url='https://github.com/febkosq8/utils-scripts/releases/latest/download'

# The name in the log lines and of the state file.
state_script='shell-profile'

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

# Usage: has_block FILE NAME.
has_block() {
    grep -Fxqs -e "$(block_marks "$2")" "$1"
}

# Usage: update_profile FILE SETTINGS NAME. The same as update_block, but node and pnpm keep working when only the old block loaded them.
update_profile() {
    # The part of FILE between the two lines of the old block, with the marks of now or of earlier versions, without comments.
    node_lines=$(awk -v mark="# $fus_mark$3 settings - " -v old="# <--Febkosq8 $3 - " '
        $0 == mark "start" || $0 == old "start-->" { inside = 1 }
        $0 == mark "end" || $0 == old "end-->" { inside = 0 }
        inside && !/^[ \t]*#/ && /nvm\.sh|PNPM_HOME/' "$1" 2>/dev/null) || :
    fus_stamp <"$2" >"$work_dir/stamped"
    update_block "$1" "$work_dir/stamped" "$3"
    if has_block "$1" node; then
        debug "'$1' has the node block already."
        return 0
    elif [ -n "$node_lines" ]; then
        log "The old '$3' block loaded nvm or pnpm, so '$1' gets the node block of node.sh for that."
    elif [ "$3" = .zshrc ] && has_block "$HOME/.bashrc" node; then
        log "Bash loads nvm and pnpm with the node block, so '$1' gets it too."
    else
        debug "The old '$3' block in '$1' loaded no nvm or pnpm, so there is no node block to add."
        return 0
    fi
    node_block >"$work_dir/node-block"
    update_block "$1" "$work_dir/node-block" node
    # The node block only knows the usual folders.
    pnpm_home=$HOME/.local/share/pnpm
    case $node_lines in
        *nvm.sh*) [ -s "$HOME/.nvm/nvm.sh" ] || warn "nvm is not in '$HOME/.nvm', so a new terminal may not find it. Your old lines are in '$block_backup'." ;;
    esac
    case $node_lines in
        *PNPM_HOME*) [ ! -e "$pnpm_home/pnpm" ] || [ -e "$pnpm_home/bin/pnpm" ] ||
            warn "pnpm is not in '$pnpm_home/bin', so a new terminal may not find it. Your old lines are in '$block_backup'." ;;
    esac
}

# Asks for all that no option gave.
questions() {
    if [ -z "$zsh" ]; then
        # After an earlier run with zsh, a no would leave its old settings in place.
        zsh_now=n
        if has_block "$HOME/.zshrc" .zshrc; then
            zsh_now=y
            debug "'$HOME/.zshrc' has the block of an earlier run, so yes is the default."
        else
            debug "'$HOME/.zshrc' has no block of an earlier run, so no is the default."
        fi
        ask_yes "Also set up zsh? It is a shell like Bash that suggests commands as you type" "$zsh_now"
        zsh=$answer
    elif [ -n "$default_zsh" ]; then
        from_flag "Set up zsh" --default-zsh yes
    else
        from_flag "Set up zsh" --zsh yes
    fi
    debug "Default shell now: $(quoted "$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f7)")."
    if [ -z "$default_zsh" ]; then
        default_zsh=0
        if [ "$zsh" -eq 0 ]; then
            debug "Not asked about the default shell, as zsh is not set up."
        elif can_ask && case $(getent passwd "$(id -un)" 2>/dev/null) in */zsh) true ;; *) false ;; esac; then
            log "zsh is your default shell already."
        else
            ask_yes "Make zsh your default shell? A new login then starts zsh by itself" n
            default_zsh=$answer
        fi
    else
        from_flag "Make zsh your default shell" --default-zsh yes
    fi
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    zsh=
    default_zsh=
    while [ $# -gt 0 ]; do
        case $1 in
            --zsh) zsh=1; shift ;;
            --default-zsh) zsh=1; default_zsh=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_no_sudo "changes your own files"
    machine_end

    back_run questions 'zsh default_zsh'
    debug "Set up zsh: $zsh. Make zsh default: $default_zsh."
    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0

    run curl -fsSL "$files_url/bashrc.bash" -o "$work_dir/bashrc.bash" || fail "Could not download bashrc.bash."
    if [ "$zsh" -eq 1 ]; then
        run curl -fsSL "$files_url/zshrc.zsh" -o "$work_dir/zshrc.zsh" || fail "Could not download zshrc.zsh."
        # RHEL-like systems only have the two plugins in EPEL. The zsh settings also work without them.
        if ! install_packages zsh zsh-autosuggestions zsh-syntax-highlighting; then
            warn "Could not install zsh with its plugins. Trying zsh alone."
            # Without sudo, a zsh that is there already still gets its settings.
            install_packages zsh || { command -v zsh >/dev/null 2>&1 && warn "Could not install or update zsh. The one that is here stays."; }
        fi
    fi

    update_profile "$HOME/.bashrc" "$work_dir/bashrc.bash" .bashrc
    [ "$zsh" -eq 0 ] || update_profile "$HOME/.zshrc" "$work_dir/zshrc.zsh" .zshrc

    if [ "$default_zsh" -eq 1 ]; then
        run sudo usermod -s "$(command -v zsh)" "$(id -un)"
        success "zsh is now your default shell."
    fi
    warn_session "Log out and in again to use the new settings."
}

main "$@"
