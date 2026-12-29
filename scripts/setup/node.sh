#!/bin/sh
# Installs nvm and Node.js for the current user, and pnpm or PM2 when asked. A marked block in .bashrc and .zshrc loads them.
# On an update, the global npm packages come along in their newest versions.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/node.sh | sh -s -- [--node-version <nodeVersion>] [--node-skip-global-packages] [--pnpm] [--pm2] [--uninstall] [--delete-data] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.10.0'
title='Node.js setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs nvm and Node.js for the current user, and pnpm or PM2 when asked. A marked block in .bashrc and .zshrc loads them.'
usage='node.sh [--node-version <nodeVersion>] [--node-skip-global-packages] [--pnpm] [--pm2] [--uninstall] [--delete-data] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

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

# nvm only works inside bash. Once the new Node.js is there, it comes first in PATH, as nvm updates the npm of that one.
with_nvm() {
    PATH="${node_bin:+$node_bin:}$PATH" bash -c '. "$NVM_DIR/nvm.sh" --no-use && "$@"' bash "$@" </dev/null
}

# The same as with_nvm, for a command that changes something. It is shown first.
run_nvm() {
    # shellcheck disable=SC2016 # The inner bash expands these.
    run_in_path "$node_bin" bash -c '. "$NVM_DIR/nvm.sh" --no-use && "$@"' bash "$@"
}

# Usage: show_in_path FOLDERS COMMAND ARGS... Shows a command that runs with FOLDERS first in PATH. FOLDERS can be empty.
show_in_path() {
    path_shown=${1:+PATH=$(shell_quote "$1"):\$PATH }
    shift
    say RUN "$path_shown$(command_text "$@")"
}

# Usage: run_in_path FOLDERS COMMAND ARGS... Shows it, and then runs it.
run_in_path() {
    show_in_path "$@"
    path_first=$1
    shift
    PATH="${path_first:+$path_first:}$PATH" "$@" </dev/null
}

# Usage: same_as_registry NAME VERSION FOLDER. npm does not keep where a global package came from, and a name can belong to a
# stranger in the registry. So this checks that each file the registry has for this version is the same in FOLDER. Nothing in the
# download is run. Extra files in FOLDER are fine, as an install step can add some.
same_as_registry() {
    copy=$work_dir/copy
    rm -rf "$copy"
    mkdir -p "$copy/files"
    show_in_path "$old_bin" npm pack "$1@$2" --ignore-scripts
    busy_start "Checking $1..."
    if (
        # In an empty folder, so the npm settings of a project do not count.
        cd "$copy" &&
            PATH="$old_bin:$PATH" npm pack "$1@$2" --ignore-scripts &&
            tar -xzf ./*.tgz -C files --strip-components=1 &&
            chmod -R u+rwX files &&
            cd files && [ -f package.json ] &&
            find . -type f -exec sha256sum {} + >"$copy/sums" &&
            cd "$3" && sha256sum -c "$copy/sums"
    ) >"$copy/log" 2>&1 </dev/null; then
        busy_stop
        debug "'$1' '$2' matches the registry."
        return 0
    fi
    busy_stop
    debug "'$1' '$2' does not match the registry: $(grep -E 'FAILED|npm (error|ERR!)|not found' "$copy/log" | head -n 1 | grep . || echo "$none_text")"
    return 1
}

# Puts the global packages of the default Node.js version in $packages, one per line with a tab before the version, and the
# names of those that must not be fetched by name in $left_out. $problem stays empty, for once.
find_packages() {
    problem=
    old_bin=$(with_nvm nvm which default 2>/dev/null) || { debug "nvm has no default Node.js version, so there are no global packages to bring along."; return 0; }
    old_bin=${old_bin%/*}
    debug "Folder of the Node.js version of now: '$old_bin'."
    [ -x "$old_bin/npm" ] || { debug "It has no npm, so there are no global packages to bring along."; return 0; }
    # npm also fails when it only has something to say about a package, so the list counts and not the exit code.
    # A line is FOLDER:NAME@VERSION, with NAME@npm:OTHER@VERSION for an alias.
    busy_start 'Looking at your global packages...'
    found=$(PATH="$old_bin:$PATH" npm ls -g --depth=0 --parseable --long 2>/dev/null </dev/null) || :
    busy_stop
    [ -n "$found" ] || { warn "npm could not list your global packages, so none are brought along."; return 0; }
    found=$(printf '%s\n' "$found" | grep '^[^:]*/node_modules/' | grep -Ev '^[^:]*/node_modules/(npm|corepack):') || { debug "There are no global packages next to npm and corepack."; return 0; }
    found_count=$(printf '%s\n' "$found" | wc -l | tr -d ' ')
    found_s=s
    [ "$found_count" -gt 1 ] || found_s=
    log "Checking '$found_count' global package$found_s with npm."
    while IFS= read -r line; do
        folder=${line%%:*}
        name=${folder##*/node_modules/}
        case ${line#*:} in
            "$name@"*) found_version=${line#*:"$name@"}; found_version=${found_version%%:*} ;;
            *) found_version= ;;
        esac
        if [ ! -L "$folder" ] &&
            printf '%s %s\n' "$name" "$found_version" | grep -Eq '^(@[A-Za-z0-9~_][A-Za-z0-9._~-]*/)?[A-Za-z0-9~_][A-Za-z0-9._~-]* [0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.+-]+)?$' &&
            # The install script of pnpm replaces some of its files, so they never match. It is safe to fetch by name.
            { [ "$name" = pnpm ] || same_as_registry "$name" "$found_version" "$folder"; }; then
            packages="$packages$name$tab$found_version
"
        else
            [ ! -L "$folder" ] || debug "'$name' is a link to another folder, so it did not come from the registry."
            [ -n "$found_version" ] || debug "npm shows no plain version for '$name', such as for one with another name in the registry."
            left_out="$left_out${left_out:+, }'$name'"
        fi
    done <<EOF
$found
EOF
    rm -rf "$work_dir/copy"
    packages=${packages%?}
    [ -z "$left_out" ] || warn "Not brought along, as they do not match the npm registry: $left_out. Add them again yourself."
}

# Shows the packages in $packages, but not while kept answers are given again.
packages_show() {
    [ -z "$say_off" ] || return 0
    table_rows 'Package|Version now' "$packages"
    printf '  %s%s%s\n' "$color_bold$color_magenta" "$table_head" "$color_off"
    printf '%s\n' "$table_body" | awk '{ print "  " $0 }'
}

# Shows the packages in $packages, and asks if they should come along.
ask_packages() {
    packages_count=$(printf '%s\n' "$packages" | wc -l | tr -d ' ')
    packages_show
    ask_show=packages_show
    if [ "$packages_count" -eq 1 ]; then
        ask_yes "Bring your '1' global package along, in its newest version?" y
    else
        ask_yes "Bring your '$packages_count' global packages along, in their newest versions?" y
    fi
    bring=$answer
}

# Usage: brings NAME. Whether this package is in $packages.
brings() {
    printf '%s\n' "$packages" | cut -f 1 | grep -Fxq "$1"
}

# Usage: log_version NAME. Logs the version that a global package now has. Read from its files, as pnpm can show another version
# inside a project.
log_version() {
    success "'$1' is now version '$("$node_bin/node" -p 'require(process.argv[1]).version' "${node_bin%/*}/lib/node_modules/$1/package.json" 2>/dev/null || echo unknown)'."
}

# Sets $node_now to the version of the new Node.js. Returns 1 when it does not start, with the reason in the file node-error.
node_starts() {
    node_now=$("$node_bin/node" --version 2>"$work_dir/node-error" </dev/null) && [ -n "$node_now" ]
}

# Stops the script when the new Node.js does not start. Version 26 needs libatomic, which a small system such as a container can lack.
check_node() {
    ! node_starts || return 0
    if grep -q 'libatomic\.so' "$work_dir/node-error"; then
        # On Arch Linux it is a package of its own too, which gcc-libs brings along, but not every system has that.
        atomic_package=libatomic atomic_command='pacman -S'
        if command -v apt-get >/dev/null 2>&1; then
            atomic_package=libatomic1 atomic_command='apt-get install'
        elif command -v dnf >/dev/null 2>&1; then
            atomic_command='dnf install'
        fi
        log "Node.js needs the package '$atomic_package', which is missing. Installing it."
        install_packages "$atomic_package" ||
            fail "Node.js cannot start without '$atomic_package'. Run this as root, and then this script again: $atomic_command $atomic_package"
        ! node_starts || return 0
    fi
    fail "Node.js '$node_version' is installed, but does not start: $(quoted "$(head -n 1 "$work_dir/node-error")")"
}

# nvm picks the newest npm that works with this Node.js version.
update_npm() {
    log "Updating npm."
    if run_nvm nvm install-latest-npm; then
        log_version npm
    else
        warn "Could not update npm. The one that came with Node.js stays."
    fi
}

# Installs the packages in $packages in the new Node.js version, without pnpm and PM2 when those had a question or a step of their own.
bring_packages() {
    while IFS=$tab read -r name found_version; do
        case $name:$pm2:$pm2_asked in pnpm:*|pm2:1:*|pm2:*:1) debug "'$name' had a question or a step of its own already."; continue ;; esac
        log "Installing the newest '$name'. It was version '$found_version'."
        if run_in_path "$node_bin" npm install -g "$name@latest" 2>"$work_dir/npm-messages"; then
            cat "$work_dir/npm-messages"
            log_version "$name"
            [ "$name" != pm2 ] || pm2_brought=1
            # npm 12 and newer block install scripts, and then name the packages to allow. It can be one that this package uses.
            blocked=$(sed -n 's/.*npm install -g --allow-scripts=\([A-Za-z0-9@/._~,-]*\).*/\1/p' "$work_dir/npm-messages" | head -n 1)
            [ -z "$blocked" ] ||
                warn "'$name' may not work fully, as npm blocked an install script. If you trust it, run: npm install -g --allow-scripts='$blocked' '$name@latest'"
        else
            cat "$work_dir/npm-messages"
            warn "Could not install '$name'. Add it again yourself."
        fi
    done <<EOF
$packages
EOF
}

# pnpm keeps its global packages outside the Node.js folder, together with where each one came from, so it can update them itself.
update_pnpm_packages() {
    pnpm_path=$node_bin:$pnpm_home/bin:$pnpm_home
    PATH="$pnpm_path:$PATH" pnpm ls -g --depth=0 --parseable 2>/dev/null </dev/null | grep -q '/node_modules/' ||
        { debug "pnpm is not installed or has no global packages of its own, so there are none to update."; return 0; }
    log "Updating the global packages of pnpm."
    run_in_path "$pnpm_path" pnpm update --global --latest || warn "Could not update the global packages of pnpm."
}

# Sets the start at boot, also when it is already there, so it uses the new Node.js version. Running apps go on.
start_pm2_at_boot() {
    run sudo env PATH="$node_bin:$PATH" "$node_bin/pm2" startup systemd -u "$(id -un)" --hp "$HOME" </dev/null
}

# Prints where a Node.js is that nvm did not put in ~/.nvm, such as one from apt or from an nvm in another folder. Call it before
# NVM_DIR gets its new value.
find_other_node() {
    for other_dir in "${NVM_DIR:-}" "${XDG_CONFIG_HOME:-$HOME/.config}/nvm"; do
        [ -n "$other_dir" ] && [ -s "$other_dir/nvm.sh" ] && [ "$other_dir" != "$HOME/.nvm" ] || continue
        printf "nvm in '%s'\n" "$other_dir"
        return 0
    done
    other_path=$(command -v node) || return 0
    # It can be a link to one of ~/.nvm, for programs that do not read .bashrc.
    case $(readlink -f "$other_path" 2>/dev/null || :) in "$(readlink -f "$HOME/.nvm" 2>/dev/null || echo "$HOME/.nvm")"/*) return 0 ;; esac
    printf "version '%s' in '%s'\n" "$("$other_path" --version 2>/dev/null </dev/null || echo unknown)" "$other_path"
}

# Sets $version_now to the default for the question about the version. $problem stays empty, for once.
find_version() {
    problem=
    # nvm keeps the version that was asked for here, such as 26 or lts/*.
    version_now=$(head -n 1 "$NVM_DIR/alias/default" 2>/dev/null) || :
    debug "Default version in '$NVM_DIR/alias/default': $(quoted "$version_now")."
    [ -n "$version_now" ] && [ -n "$(check_version "$version_now")" ] || return 0
    # It can be another name, such as stable. Then the version that nvm uses for it stays.
    version_name=$version_now
    version_now=$(with_nvm nvm version default 2>/dev/null) || :
    [ -z "$(check_version "$version_now")" ] || version_now=
    warn "The default Node.js version has the name '$version_name', which this script does not take. This run uses '${version_now:-lts/*}' as the default."
}

# Asks for all that no option gave.
questions() {
    if [ -z "$other_node" ]; then
        debug "There is no Node.js from another source than '$NVM_DIR'."
    elif [ -s "$NVM_DIR/nvm.sh" ]; then
        warn "There is also a Node.js that is not from '$NVM_DIR': $other_node. It stays as it is."
    else
        warn "Node.js is here already, but not from '$NVM_DIR': $other_node. It stays, and this script installs a second one next to it."
        if can_ask; then
            ask_yes "Install a second Node.js with nvm? New terminals then use that one" n
            [ "$answer" -eq 1 ] || { state_no=1; exit 1; }
        fi
    fi
    if [ -z "$node_version" ]; then
        once 'version_now problem' find_version
        ask "Node.js version, such as 26. lts/* is the newest long-term version" "${version_now:-lts/*}" check_version
        [ -z "$back" ] || return 0
        node_version=$answer
    else
        from_flag "Node.js version" --node-version "$node_version"
    fi

    # Without an earlier nvm, there is nothing to bring along and no question.
    if [ ! -s "$NVM_DIR/nvm.sh" ]; then
        debug "There is no nvm in '$NVM_DIR' yet, so there are no global packages to bring along."
    elif [ "$bring" -eq 0 ]; then
        from_flag "Bring your global packages along" --node-skip-global-packages no
    else
        once 'packages left_out problem' find_packages
        [ -z "$packages" ] || ask_packages
        [ -z "$back" ] || return 0
    fi
    ! systemctl is-enabled --quiet "pm2-$(id -un)" 2>/dev/null || pm2_boot=1
    if [ "$pm2_boot" -eq 1 ]; then debug "PM2 starts at boot already."; else debug "PM2 does not start at boot now."; fi
    pnpm_given=$pnpm pm2_given=$pm2
    pnpm_own=
    for pnpm_file in "$pnpm_home/bin/pnpm" "$pnpm_home/pnpm"; do
        [ ! -e "$pnpm_file" ] || pnpm_own=$pnpm_file
    done
    if [ -n "$pnpm_own" ]; then
        log "pnpm from its own installer is here: '$pnpm_own'. It stays as it is. To update it, run: pnpm self-update"
        # A second one from npm only comes when it is asked for with an option, or is there already.
        brings pnpm || pnpm=${pnpm:-0}
    fi
    # For one that is here already, the default is the answer about all packages. After a no it can go. pnpm always takes its own step,
    # as that allows its install script.
    update_default=n
    [ "$bring" -eq 0 ] || update_default=y
    if [ -n "$pnpm_given" ]; then
        from_flag "Install pnpm" --pnpm yes
    elif [ -z "$pnpm" ] && brings pnpm; then
        ask_yes "Update pnpm too? It is one of your global packages" "$update_default"
        [ -z "$back" ] || return 0
        pnpm=$answer
        if can_ask && [ "$pnpm" -eq 0 ]; then
            ask_yes "Uninstall the pnpm that npm installed?" n
            [ -z "$back" ] || return 0
            pnpm_remove=$answer
        fi
    elif [ -z "$pnpm" ]; then
        ask_yes "Also install pnpm? It installs Node.js packages, faster than npm" n
        [ -z "$back" ] || return 0
        pnpm=$answer
    fi
    if [ -n "$pm2_given" ]; then
        from_flag "Install PM2 and start it at boot" --pm2 yes
        return 0
    fi
    if can_ask && [ "$pm2_boot" -eq 1 ] && brings pm2; then
        pm2_asked=1
        ask_yes "Update PM2 too? It is one of your global packages, and starts at boot" "$update_default"
    else
        ask_yes "Also install PM2 and start it at boot? It keeps Node.js apps running" n
    fi
    [ -z "$back" ] || return 0
    pm2=$answer
    if can_ask && [ "$pm2_boot" -eq 1 ] && [ "$pm2" -eq 0 ]; then
        ask_yes "Uninstall PM2? It starts at boot now, and all its apps stop" n
        [ -z "$back" ] || return 0
        pm2_remove=$answer
    fi
}

# Usage: remove_pm2_boot FOLDER. Takes PM2 out of the start at boot, and stops it with all its apps. FOLDER has the pm2 command.
remove_pm2_boot() {
    pm2_service=pm2-$(id -un).service
    pm2_file=/etc/systemd/system/$pm2_service
    if [ -e "$pm2_file" ]; then
        sudo true || fail "PM2 starts at boot, and removing that needs sudo. Run this as a user who can use sudo. Nothing was removed."
        run sudo systemctl disable --now "$pm2_service" </dev/null || warn "Could not stop the service '$pm2_service'."
        run sudo rm -f "$pm2_file" </dev/null
        run sudo systemctl daemon-reload </dev/null || debug "systemd reads its files again at the next start."
    else
        debug "PM2 does not start at boot, as there is no '$pm2_file'."
    fi
    # Without the service it can still run in the background.
    if [ -S "$HOME/.pm2/rpc.sock" ] && [ -x "$1/pm2" ]; then
        run_in_path "$1" pm2 kill || warn "Could not stop PM2. Its apps end when this computer restarts."
    fi
}

# Usage: remove_package NAME. Uninstalls a global package of the Node.js version in $old_bin.
remove_package() {
    if [ ! -x "$old_bin/npm" ]; then
        debug "There is no npm in '$old_bin', so '$1' is not there either."
    elif run_in_path "$old_bin" npm uninstall -g "$1"; then
        success "'$1' is uninstalled."
    else
        warn "Could not uninstall '$1'. Do it yourself: npm uninstall -g $1"
    fi
}

# Removes PM2 and pnpm when the user said so.
remove_unwanted() {
    [ $((pnpm_remove + pm2_remove)) -gt 0 ] || return 0
    old_bin=$(with_nvm nvm which default 2>/dev/null) || old_bin=
    old_bin=${old_bin%/*}
    if [ "$pm2_remove" -eq 1 ]; then
        remove_pm2_boot "$old_bin"
        pm2_boot=0
        remove_package pm2
    fi
    [ "$pnpm_remove" -eq 0 ] || remove_package pnpm
}

# Usage: remove_nvm_lines FILE. Takes the lines that the installer of nvm itself writes out of FILE, which is saved first. Only whole
# lines that start at the left count, as one inside an "if" can be all that is in there.
remove_nvm_lines() {
    [ -f "$1" ] || return 0
    awk '
        /^export NVM_DIR=/ { next }
        /^(\[ -s "\$NVM_DIR\/(nvm\.sh|bash_completion)" \] && )?(\\?\.|source) "\$NVM_DIR\/(nvm\.sh|bash_completion)"[ \t]*(#.*)?$/ { next }
        { print }
    ' "$1" >"$work_dir/new"
    if cmp -s "$1" "$work_dir/new"; then
        debug "'$1' has no lines of the installer of nvm."
    else
        block_save "$1"
        block_write "$1"
    fi
    ! grep -Eq '^[^#]*nvm\.sh' "$1" || warn "'$1' still has a line of your own that loads nvm. Remove it yourself."
}

# Removes nvm with all its Node.js versions and their global packages, PM2 at boot, and the lines in the shell files that load them.
uninstall() {
    node_bin=$(with_nvm nvm which default 2>/dev/null) || node_bin=
    node_bin=${node_bin%/*}
    remove_pm2_boot "$node_bin"
    # .profile and .bash_profile never get our block, but the installer of nvm can choose them.
    for shell_file in .bashrc .zshrc .profile .bash_profile; do
        remove_block "$HOME/$shell_file" node
        case $other_node in
            'nvm in'*) debug "The other lines about nvm in '$HOME/$shell_file' stay, as they can be for the one that stays." ;;
            *) remove_nvm_lines "$HOME/$shell_file" ;;
        esac
    done
    run rm -rf "$NVM_DIR"
    success "nvm, its Node.js versions and their global packages are removed."
    [ -z "$other_node" ] || log "There is also a Node.js that is not from '$NVM_DIR': $other_node. It stays as it is."
    # The question names this folder, so one that PNPM_HOME points to stays.
    [ "$delete_data" -eq 0 ] || delete_data_folder "$HOME/.local/share/pnpm"
    [ ! -e "$pnpm_home" ] || log "The packages of pnpm are still in '$pnpm_home'. If you do not need them, delete that folder yourself."
    warn_session "Open a new terminal, as this one still knows the old Node.js."
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    uninstall=0
    delete_data=
    node_version=
    node_bin=
    pnpm=
    pm2=
    # Whether to bring the global packages along. The question can turn it off too.
    bring=1
    packages=
    left_out=
    pm2_boot=0
    pm2_brought=0
    # Whether PM2 had a question about its update, and which of the two must go.
    pm2_asked=0
    pm2_remove=0
    pnpm_remove=0
    pnpm_home=${PNPM_HOME:-$HOME/.local/share/pnpm}
    tab=$(printf '\t')
    while [ $# -gt 0 ]; do
        case $1 in
            --node-version) [ $# -ge 2 ] || fail "--node-version needs a value."; node_version=$2; shift 2 ;;
            --node-skip-global-packages) bring=0; shift ;;
            --pnpm) pnpm=1; shift ;;
            --pm2) pm2=1; shift ;;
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
    machine_no_sudo "installs for your own user"
    machine_check "is bash installed"
    if command -v bash >/dev/null 2>&1; then machine_passed "bash is installed."; else machine_failed "nvm needs bash. Install it first."; fi
    machine_end

    check_given check_version "$node_version"
    other_node=$(find_other_node)
    export NVM_DIR="$HOME/.nvm"
    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0
    if [ "$uninstall" -eq 1 ]; then
        if [ -n "$delete_data" ]; then
            from_flag "Keep the packages of pnpm" --delete-data no
        elif [ -n "${FEBKOSQ8_SETUP_STEPS:-}" ]; then
            # setup-machine.sh has asked it already, and gives the option after a no.
            delete_data=0
        else
            ask_delete_data node "$HOME"
        fi
        uninstall
        return 0
    fi
    back_run questions 'node_version bring packages left_out pnpm pm2 pm2_asked pm2_remove pnpm_remove'
    debug "Node.js version: $node_version. pnpm: $pnpm. PM2: $pm2. Bring global packages: $bring."
    debug "Uninstall pnpm: $pnpm_remove. Uninstall PM2: $pm2_remove."

    # PM2 needs sudo at the very end, so its password is asked for now, with the other questions.
    [ "$pm2" -eq 0 ] || sudo true || fail "PM2 needs sudo to start at boot. Run this as a user who can use sudo, or leave PM2 out."
    remove_unwanted

    nvm_now=
    [ ! -s "$NVM_DIR/nvm.sh" ] || nvm_now=$(with_nvm nvm --version 2>/dev/null) || :
    debug "nvm version now: $(quoted "$nvm_now"). This script installs '${nvm_version#v}', unless a version that is not older is there."
    if [ -s "$NVM_DIR/nvm.sh" ] &&
        { [ -z "$nvm_now" ] || [ "$(printf '%s\n' "$nvm_now" "${nvm_version#v}" | sort -V | tail -n 1)" = "$nvm_now" ]; }; then
        log "nvm is already installed."
    else
        log "Installing nvm '$nvm_version'."
        run curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/$nvm_version/install.sh" -o "$work_dir/nvm.sh" ||
            fail "Could not download the nvm installer."
        run mkdir -p "$NVM_DIR"
        # Downloads files instead of using git, so it also works when git sends GitHub traffic over SSH.
        # PROFILE=/dev/null stops it adding lines to your shell files. The marked block below loads nvm.
        run env METHOD=script PROFILE=/dev/null bash "$work_dir/nvm.sh" </dev/null
    fi

    log "Installing Node.js '$node_version'."
    run_nvm nvm install "$node_version"
    run_nvm nvm alias default "$node_version"
    node_bin=$(with_nvm nvm which default)
    node_bin=${node_bin%/*}
    debug "Node.js folder: $node_bin."
    check_node
    success "Node.js is now version '$node_now'."
    update_npm

    if [ "$pnpm" -eq 1 ]; then
        log "Installing the newest pnpm."
        # npm installs it beside node. The pnpm installer would add its own lines to your shell files.
        # npm 12 and newer block install scripts. The one of pnpm puts its native program in place, so only that one is allowed.
        run_in_path "$node_bin" npm install -g --allow-scripts=pnpm pnpm@latest
        log_version pnpm
        # In an empty folder, as a project can ask for another pnpm.
        if ! (cd "$work_dir" && PATH="$node_bin:$PATH" pnpm --version) >/dev/null 2>&1 </dev/null; then
            warn "pnpm does not run with this Node.js version. Run this again with a newer Node.js version."
        elif grep -Iq . "${node_bin%/*}/lib/node_modules/pnpm/pnpm" 2>/dev/null; then
            # A text file there is the stand-in that starts pnpm with Node.js. The native program is a binary file.
            warn "pnpm works, but still runs through Node.js, which is slower. To finish it, run: npm install -g --allow-scripts=pnpm pnpm@latest"
        fi
    fi

    if [ "$pm2" -eq 1 ]; then
        log "Installing the newest PM2 and starting it at boot."
        run_in_path "$node_bin" npm install -g pm2@latest
        log_version pm2
        start_pm2_at_boot
        [ "$pm2_boot" -eq 1 ] || warn "After you start your apps, run: pm2 save"
    fi

    if [ "$bring" -eq 1 ]; then
        [ -z "$packages" ] || bring_packages
        update_pnpm_packages
    fi
    if [ "$pm2_brought" -eq 1 ] && [ "$pm2_boot" -eq 1 ]; then
        log "Setting the start of PM2 at boot again, for the new Node.js version."
        start_pm2_at_boot || { pm2_boot=0; warn "PM2 still starts at boot with the old Node.js version. Run this script again with --pm2."; }
    fi

    node_block >"$work_dir/block"
    update_block "$HOME/.bashrc" "$work_dir/block" node
    if [ -f "$HOME/.zshrc" ] || command -v zsh >/dev/null 2>&1; then
        update_block "$HOME/.zshrc" "$work_dir/block" node
    else
        debug "There is no '$HOME/.zshrc' and no zsh, so only .bashrc gets the block."
    fi

    if [ ! -f "$HOME/.bash_profile" ]; then
        debug "There is no '$HOME/.bash_profile' that could keep .bashrc from loading."
    elif ! grep -q 'bashrc' "$HOME/.bash_profile"; then
        warn "'$HOME/.bash_profile' does not load .bashrc, so node may be missing after login."
    else
        debug "'$HOME/.bash_profile' loads .bashrc."
    fi
    warn_session "Open a new terminal to use Node.js '$node_now'."
    if [ "$pm2_boot" -eq 1 ] && [ $((pm2 + pm2_brought)) -gt 0 ]; then
        warn "Your PM2 apps still run with the old Node.js version. When it suits you, do this:"
        printf '  %s\n' '1. Open a new terminal.' '2. Stop PM2 and all its apps: pm2 kill' '3. Start your apps again.' \
            '4. Keep them for the next boot: pm2 save'
    fi
}

main "$@"
