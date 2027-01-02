#!/bin/sh
# Installs the newest Git from a source that the system trusts, such as the Git team's own one for Ubuntu.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/latest-git.sh | sudo sh -s -- [--uninstall] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.7.1'
title='Latest Git setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs the newest Git from a source that the system trusts, such as the Git team'\''s own one for Ubuntu.'
usage='latest-git.sh [--uninstall] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

backports_file=/etc/apt/sources.list.d/debian-backports.sources

# The name in the log lines and of the state file.
state_script='latest-git'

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

# Usage: os_is ID.
os_is() {
    grep -Eq "^ID=\"?$1\"?$" /etc/os-release
}

# Takes Git from Debian's own backports when they have it. They are always newer than the normal packages.
git_debian() {
    backports=$(sed -n 's/^VERSION_CODENAME=//p' /etc/os-release | tr -d '"')-backports
    backports_added=0
    # A file of an earlier run is written again, and stays when Git is not in there, as other packages can come from it.
    backports_ours=0
    ! is_managed "$backports_file" || backports_ours=1
    show_read apt-cache policy
    if [ "$backports_ours" -eq 0 ] && apt-cache policy | grep -q "n=$backports"; then
        debug "'$backports' is a package source of this system already."
    elif show_read curl -fsSL "https://deb.debian.org/debian/dists/$backports/Release" -o /dev/null &&
        curl -fsSL "https://deb.debian.org/debian/dists/$backports/Release" -o /dev/null; then
        [ "$backports_ours" -eq 1 ] || { log "Adding Debian's own package source '$backports'."; backports_added=1; }
        show_write "$backports_file"
        cat > "$backports_file" <<EOF
$(fus_header 'Debian backports package source')
Types: deb
URIs: http://deb.debian.org/debian
Suites: $backports
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
        update_packages
    else
        debug "Debian has no '$backports', or its address did not answer. Nothing is written."
    fi
    show_read apt-cache madison git
    if apt-cache madison git | grep -q " $backports/"; then
        debug "'$backports' has Git."
        run apt-get -o DPkg::Lock::Timeout=120 install -y -t "$backports" git </dev/null
        return 0
    fi
    log "Debian has no newer Git in '$backports'. Installing its normal one."
    if [ "$backports_added" -eq 1 ]; then
        run rm -f "$backports_file"
        update_packages
    fi
    run apt-get -o DPkg::Lock::Timeout=120 install -y git </dev/null
}

# Removes the package source that this script added. Git stays, in the version it has now.
uninstall() {
    if is_managed "$backports_file"; then
        run rm -f "$backports_file"
    elif grep -rqs 'git-core/ppa' /etc/apt/sources.list /etc/apt/sources.list.d; then
        run add-apt-repository -y -n --remove ppa:git-core/ppa </dev/null
    else
        log "There is no package source of this script here, so nothing was removed. Git stays."
        return 0
    fi
    update_packages
    success "The package source for the newest Git is removed. Git itself stays, in the version it has now."
}

main() {
    load_shared common.sh
    state_start "$@"
    uninstall=0
    while [ $# -gt 0 ]; do
        case $1 in
            --uninstall) uninstall=1; shift ;;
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
    [ "$uninstall" -eq 0 ] || { uninstall; return 0; }

    debug "Git before this: $(quoted "$(git --version 2>/dev/null)"). System ID: $(quoted "$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"')")."
    if command -v apt-get >/dev/null 2>&1; then
        run export DEBIAN_FRONTEND=noninteractive
        update_packages
        if os_is ubuntu; then
            log "Adding the package source of the Git team."
            run apt-get -o DPkg::Lock::Timeout=120 install -y software-properties-common </dev/null
            # Without its own update of the package list, as that one does not wait for the lock.
            run add-apt-repository -y -n ppa:git-core/ppa </dev/null
            update_packages
            run apt-get -o DPkg::Lock::Timeout=120 install -y git </dev/null
        elif os_is debian; then
            git_debian
        else
            log "Installing the newest Git that this system offers."
            run apt-get -o DPkg::Lock::Timeout=120 install -y git </dev/null
        fi
    elif command -v dnf >/dev/null 2>&1; then
        log "Installing the newest Git that this system offers."
        run dnf install --refresh -y git </dev/null
        run dnf upgrade -y git </dev/null
        os_is fedora || log "This system stays on older versions for long, so its newest Git can be behind the newest release."
    else
        # Only setup-machine.sh passes this on. Everywhere else, this script still does its one job.
        [ "$no_system_update" -eq 0 ] || fail "Arch does not support updating one package alone, and --no-system-update is on. Git stays as it is."
        warn "Arch does not support updating one package alone, so this updates the whole system."
        run pacman -Syu --needed --noconfirm git </dev/null
    fi
    debug "Git path: $(command -v git)."
    success "Installed: $(git --version)"
}

main "$@"
