#!/bin/sh
# Adds Febkosq8's shell settings to a marked block in the current user's .bashrc, and to .zshrc when asked.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/shell-profile.sh | sh -s -- [--zsh] [--default-zsh] [--bash-clear-old-settings] [--zsh-clear-old-settings] [--uninstall] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.9.0'
title='Shell profile setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Adds Febkosq8'\''s shell settings to a marked block in the current user'\''s .bashrc, and to .zshrc when asked.'
usage='shell-profile.sh [--zsh] [--default-zsh] [--bash-clear-old-settings] [--zsh-clear-old-settings] [--uninstall] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

files_url='https://github.com/febkosq8/utils-scripts/releases/latest/download'

# The zsh plugins from GitHub, for a system without a package for them. A tag can move, so the full commit hash decides what is used,
# and the tag is only for the log lines. Change both together. zshrc.zsh has the folder too.
autosuggestions_tag=v0.7.1
autosuggestions_commit=e52ee8ca55bcc56a17c828767a3f98f22a68d4eb
highlighting_tag=0.8.0
highlighting_commit=db085e4661f6aafd24e5acb5b2e17e4dd5dddf3e
plugins_dir=$HOME/.local/share/febkosq8-utils-scripts/zsh-plugins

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

# Usage: block_lines inside|outside FILE. Prints the lines of FILE that are in one of our blocks, or the other ones.
block_lines() {
    awk -v wanted="$1" -v mark="# $fus_mark" '
        /^# <--Febkosq8 .* - start-->$/ || (index($0, mark) == 1 && / settings - start$/) { inside = 1 }
        inside == (wanted == "inside") { print }
        /^# <--Febkosq8 .* - end-->$/ || (index($0, mark) == 1 && / settings - end$/) { inside = 0 }' "$2"
}

# Usage: default_file FILE. Prints the file that this system gives a new user in place of FILE, if it has one.
default_file() {
    cat "/etc/skel/${1##*/}" 2>/dev/null || :
}

# Usage: own_lines FILE. Prints the lines of FILE that are not ours, no comments, and not in the default file of this system.
own_lines() {
    default_file "$1" >"$work_dir/default"
    block_lines outside "$1" | grep -Ev '^[[:space:]]*(#|$)' | grep -vxF -f "$work_dir/default" || :
}

# Usage: ask_clear FILE NAME. Asks if the user's own lines in FILE stay, and sets $clear to 1 when they must go. It asks only the first
# time. After that, what is next to our block was kept or added on purpose.
ask_clear() {
    clear=0
    [ -f "$1" ] && ! has_block "$1" "$2" || return 0
    own_count=$(own_lines "$1" | wc -l | tr -d ' ')
    debug "Lines in '$1' that are not ours or from this system, without comments: '$own_count'."
    [ "$own_count" -gt 0 ] || return 0
    ask_yes "Keep your own '$own_count' lines in '$1'? A no clears them, and saves a copy next to it" y
    clear=$((1 - answer))
}

# Usage: clear_file FILE NAME. Leaves only the default file of this system and our blocks in FILE, which is saved first. The lines of nvm
# and pnpm go to $cleared_lines.
clear_file() {
    [ -f "$1" ] || { debug "There is no '$1' to clear."; return 0; }
    # It stops the script when the lines around our block do not match up.
    block_read "$1" "$2"
    cleared_lines=$(own_lines "$1" | grep -E '^[^#]*(nvm\.sh|PNPM_HOME)') || :
    block_save "$1"
    { default_file "$1"; block_lines inside "$1"; } >"$work_dir/new"
    log "Your old lines leave '$1'. They are still in the saved copy."
    block_write "$1"
}

# Usage: update_profile FILE SETTINGS NAME CLEAR. The same as update_block, but node and pnpm keep working when only the old block, or what
# clear_file took out, loaded them. With 1 for CLEAR, the user's own lines go first.
update_profile() {
    cleared_lines=
    [ "$4" -eq 0 ] || clear_file "$1" "$3"
    # The part of FILE between the two lines of the old block, with the marks of now or of earlier versions, without comments.
    node_lines=$cleared_lines$(awk -v mark="# $fus_mark$3 settings - " -v old="# <--Febkosq8 $3 - " '
        $0 == mark "start" || $0 == old "start-->" { inside = 1 }
        $0 == mark "end" || $0 == old "end-->" { inside = 0 }
        inside && !/^[ \t]*#/ && /nvm\.sh|PNPM_HOME/' "$1" 2>/dev/null) || :
    fus_stamp <"$2" >"$work_dir/stamped"
    update_block "$1" "$work_dir/stamped" "$3"
    if has_block "$1" node; then
        debug "'$1' has the node block already."
        return 0
    elif [ -n "$node_lines" ]; then
        log "The old '$3' settings loaded nvm or pnpm, so '$1' gets the node block of node.sh for that."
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

# Installs zsh and the packages of its plugins. One package that is not there stops the others too, so then each goes alone.
install_zsh() {
    ! install_packages zsh zsh-autosuggestions zsh-syntax-highlighting || return 0
    log "Could not install zsh and its two plugins together. Trying each one alone."
    if install_packages zsh; then
        for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
            install_packages "$plugin" || debug "There is no package for '$plugin'."
        done
    elif command -v zsh >/dev/null 2>&1; then
        # Without sudo, a zsh that is there already still gets its settings.
        warn "Could not install or update zsh. The one that is here stays."
    else
        fail "Could not install zsh."
    fi
}

# Usage: add_plugin NAME TAG COMMIT. Gets a zsh plugin from GitHub when no package gave it. Without it zsh still works, so a fault is
# only a warning.
add_plugin() {
    plugin_dir=$plugins_dir/$1
    if [ -f "/usr/share/$1/$1.zsh" ] || [ -f "/usr/share/zsh/plugins/$1/$1.zsh" ]; then
        debug "'$1' is there from a package."
        [ -e "$plugin_dir" ] || return 0
        log "'$1' now comes from a package, so the copy from GitHub is removed."
        run rm -rf "$plugin_dir" || warn "Could not remove '$plugin_dir'. zsh does not use it."
        return 0
    fi
    # The commit file is the last one written, so a copy with it is whole.
    if [ -f "$plugin_dir/$1.zsh" ] && [ "$(cat "$plugin_dir/commit" 2>/dev/null)" = "$3" ]; then
        log "'$1' '$2' from GitHub is there already."
        return 0
    fi
    log "This system has no package for '$1', so version '$2' comes from GitHub."
    if ! command -v git >/dev/null 2>&1; then
        plugin_fault="git is not installed. Install git and run this script again."
    elif ! fetch_plugin "$1" "$3"; then
        plugin_fault="the download failed."
    elif [ "$(git -C "$work_dir/$1" rev-parse HEAD)" != "$3" ]; then
        plugin_fault="the download is not commit '$3', so it is not used."
    elif ! place_plugin "$1" "$3"; then
        plugin_fault="its files could not be put in '$plugins_dir'."
    else
        success "Added '$1' '$2' from GitHub."
        return 0
    fi
    warn "Could not add '$1' to zsh: $plugin_fault"
    [ ! -f "$plugin_dir/$1.zsh" ] || log "The version of '$1' that is there stays."
}

# Usage: fetch_plugin NAME COMMIT. Gets the files of that commit in $work_dir. The Git settings of the user do not count here, as those
# can send GitHub addresses over SSH.
fetch_plugin() (
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=https GIT_TERMINAL_PROMPT=0
    git init -q "$work_dir/$1" &&
        run timeout 60 git -C "$work_dir/$1" fetch -q --depth 1 "https://github.com/zsh-users/$1" "$2" </dev/null &&
        git -C "$work_dir/$1" checkout -q FETCH_HEAD
)

# Usage: place_plugin NAME COMMIT. Swaps the checked files in, so a copy that fails leaves the old version.
place_plugin() {
    rm -rf "$work_dir/$1/.git" &&
        (umask 022 && run mkdir -p "$plugins_dir") &&
        rm -rf "$plugin_dir.new" &&
        run cp -R "$work_dir/$1" "$plugin_dir.new" &&
        printf '%s\n' "$2" >"$plugin_dir.new/commit" &&
        chmod -R u=rwX,go=rX "$plugin_dir.new" &&
        run rm -rf "$plugin_dir" &&
        run mv "$plugin_dir.new" "$plugin_dir"
}

zsh_is_default() {
    case $(getent passwd "$(id -un)" 2>/dev/null) in */zsh) return 0 ;; *) return 1 ;; esac
}

# Asks for all that no option gave.
questions() {
    if [ -n "$clear_bash" ]; then
        from_flag "Clear the old settings in '.bashrc'" --bash-clear-old-settings yes
    else
        ask_clear "$HOME/.bashrc" .bashrc
        clear_bash=$clear
    fi
    [ -z "$back" ] || return 0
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
    [ -z "$back" ] || return 0
    if [ -n "$clear_zsh" ]; then
        from_flag "Clear the old settings in '.zshrc'" --zsh-clear-old-settings yes
    elif [ "$zsh" -eq 1 ]; then
        ask_clear "$HOME/.zshrc" .zshrc
        clear_zsh=$clear
    elif has_block "$HOME/.zshrc" .zshrc; then
        # Only an answer gets here, as our block makes yes the default above.
        remove_text="Take our settings out of '$HOME/.zshrc'?"
        ! zsh_is_default || remove_text="$remove_text zsh is your default shell, so new logins then start without them"
        ask_yes "$remove_text" n
        remove_zsh=$answer
    fi
    [ -z "$back" ] || return 0
    debug "Default shell now:$(quoted "$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f7)")."
    if [ -z "$default_zsh" ]; then
        default_zsh=0
        if [ "$zsh" -eq 0 ]; then
            debug "Not asked about the default shell, as zsh is not set up."
        elif can_ask && zsh_is_default; then
            log "zsh is your default shell already."
        else
            ask_yes "Make zsh your default shell? A new login then starts zsh by itself" n
            default_zsh=$answer
        fi
    else
        from_flag "Make zsh your default shell" --default-zsh yes
    fi
}

# Takes our settings out of .zshrc, and removes the zsh plugins from GitHub. zsh itself stays, as it can be the login shell.
remove_zsh_settings() {
    remove_block "$HOME/.zshrc" .zshrc
    [ ! -e "$plugins_dir" ] || run rm -rf "$plugins_dir"
}

uninstall() {
    remove_block "$HOME/.bashrc" .bashrc
    remove_zsh_settings
    success "The shell settings are removed. zsh, if it is here, and your default shell stay as they are."
    warn_session "Log out and in again, as this session still has the old settings."
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    uninstall=0
    zsh=
    default_zsh=
    clear_bash=
    clear_zsh=
    remove_zsh=0
    while [ $# -gt 0 ]; do
        case $1 in
            --zsh) zsh=1; shift ;;
            --default-zsh) zsh=1; default_zsh=1; shift ;;
            --bash-clear-old-settings) clear_bash=1; shift ;;
            --zsh-clear-old-settings) zsh=1; clear_zsh=1; shift ;;
            --uninstall) uninstall=1; shift ;;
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

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0
    [ "$uninstall" -eq 0 ] || { uninstall; return 0; }
    back_run questions 'zsh default_zsh clear_bash clear_zsh remove_zsh'
    debug "Set up zsh: $zsh. Make zsh default: $default_zsh. Remove the zsh settings: $remove_zsh. Clear the old .bashrc: $clear_bash. Clear the old .zshrc: ${clear_zsh:-0}."

    run curl -fsSL "$files_url/bashrc.bash" -o "$work_dir/bashrc.bash" || fail "Could not download bashrc.bash."
    if [ "$zsh" -eq 1 ]; then
        run curl -fsSL "$files_url/zshrc.zsh" -o "$work_dir/zshrc.zsh" || fail "Could not download zshrc.zsh."
        install_zsh
        add_plugin zsh-autosuggestions "$autosuggestions_tag" "$autosuggestions_commit"
        add_plugin zsh-syntax-highlighting "$highlighting_tag" "$highlighting_commit"
    fi

    update_profile "$HOME/.bashrc" "$work_dir/bashrc.bash" .bashrc "$clear_bash"
    [ "$zsh" -eq 0 ] || update_profile "$HOME/.zshrc" "$work_dir/zshrc.zsh" .zshrc "$clear_zsh"
    [ "$remove_zsh" -eq 0 ] || remove_zsh_settings

    if [ "$default_zsh" -eq 1 ]; then
        run sudo usermod -s "$(command -v zsh)" "$(id -un)"
        success "zsh is now your default shell."
    fi
    warn_session "Log out and in again to use the new settings."
}

main "$@"
