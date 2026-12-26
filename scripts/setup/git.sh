#!/bin/sh
# Installs Git if it is missing and sets the current user's name, email and preferences.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/git.sh | sh -s -- [--github-user <githubNameOrUrl>] [--git-name <gitName>] [--git-email <gitEmail>] [--git-gpg-signing-key <gpgKeyId>] [--git-use-github-ssh] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.5.1'
title='Git setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs Git if it is missing and sets the current user'\''s name, email and preferences.'
usage='git.sh [--github-user <githubNameOrUrl>] [--git-name <gitName>] [--git-email <gitEmail>] [--git-gpg-signing-key <gpgKeyId>] [--git-use-github-ssh] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

# The name in the log lines and of the state file.
state_script='git'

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

install_packages() {
    if command -v apt-get >/dev/null 2>&1; then
        debug "Package manager: apt."
        run sudo apt-get update </dev/null
        run sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 install -y "$@" </dev/null
    elif command -v dnf >/dev/null 2>&1; then
        debug "Package manager: dnf."
        run sudo dnf install -y "$@" </dev/null
    else
        debug "Package manager: pacman."
        run sudo pacman -S --needed --noconfirm "$@" </dev/null
    fi
}

check_git_name() {
    [ -n "$1" ] || echo "Give your name. The option is --git-name <gitName>."
}

check_git_email() {
    if [ -z "$1" ]; then
        echo "Give your email. The option is --git-email <gitEmail>."
    elif ! printf '%s\n' "$1" | grep -Eq '^[^@[:space:]]+@[^@[:space:]]+$'; then
        printf "Not an email address: '%s'. Use one such as you@example.com.\n" "$1"
    fi
}

check_signing_key() {
    gpg --list-secret-keys "$1" >/dev/null 2>&1 ||
        printf "Signing key '%s' is not on this system. Import it first: gpg --import <pathToGpgKey>\n" "$1"
}

# Lists the GPG keys that can sign: the ID, a tab and the name.
signing_keys() {
    gpg --list-secret-keys --with-colons 2>/dev/null |
        awk -F: '$1 == "sec" { id = $5 } $1 == "uid" && id != "" { print id "\t" $10; id = "" }'
}

main() {
    load_shared common.sh questions.sh keys.sh
    state_start "$@"
    defaults=0
    github_user=
    git_name=
    git_email=
    signing_key=
    github_ssh=
    while [ $# -gt 0 ]; do
        case $1 in
            --github-user) [ $# -ge 2 ] || fail "--github-user needs a value."; github_user=$2; shift 2 ;;
            --git-name) [ $# -ge 2 ] || fail "--git-name needs a value."; git_name=$2; shift 2 ;;
            --git-email) [ $# -ge 2 ] || fail "--git-email needs a value."; git_email=$2; shift 2 ;;
            --git-gpg-signing-key) [ $# -ge 2 ] || fail "--git-gpg-signing-key needs a value."; signing_key=$2; shift 2 ;;
            --git-use-github-ssh) github_ssh=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_no_sudo "changes your own settings"
    machine_installs git Git
    machine_end

    check_given check_github "$github_user"
    check_given check_git_name "$git_name"
    check_given check_git_email "$git_email"
    check_given check_signing_key "$signing_key"
    default_name=$(git config --global user.name 2>/dev/null || true)
    default_email=$(git config --global user.email 2>/dev/null || true)
    # The GitHub account fills in what no option gave.
    if [ -n "$github_user" ] && { [ -z "$git_name" ] || [ -z "$git_email" ]; }; then
        github_profile "$(github_name "$github_user")"
        if [ -z "$problem" ]; then
            git_name=${git_name:-$profile_name} git_email=${git_email:-$profile_email}
            log "Your commits get the name '$git_name' and the email '$git_email'."
        elif can_ask; then
            warn "$problem"
        else
            fail "$problem"
        fi
    fi
    [ -n "$git_name" ] || { ask "Name for your commits" "$default_name" check_git_name; git_name=$answer; }
    [ -n "$git_email" ] || { ask "Email for your commits" "$default_email" check_git_email; git_email=$answer; }
    if [ -z "$signing_key" ]; then
        keys=$(signing_keys)
        # The key that signs already is the default.
        key_now=
        ! can_ask || key_now=$(git config --global user.signingkey 2>/dev/null) || :
        printf '%s\n' "$keys" | cut -f 1 | grep -Fxq -e "${key_now:-none}" || key_now=none
        table_rows 'Key|Name' "none${keys:+
$keys}"
        choose "GPG key that signs your commits" "$key_now" "$table_body" "$table_head"
        [ "$answer" = none ] || signing_key=$answer
    fi
    if [ -z "$github_ssh" ] && can_ask && git config --global --get-all url.git@github.com:.insteadOf >/dev/null 2>&1; then
        github_ssh=1
        log "Git uses SSH for every GitHub address already."
    fi
    [ -n "$github_ssh" ] || { ask_yes "Use SSH for every GitHub address? Git then uses your SSH key, which GitHub must know" n; github_ssh=$answer; }
    debug "Name: $git_name. Email: $git_email. Signing key: ${signing_key:-none}. GitHub SSH: $github_ssh."

    command -v git >/dev/null 2>&1 || install_packages git

    run git config --global user.name "$git_name"
    run git config --global user.email "$git_email"
    run git config --global pull.rebase false
    success "Name and email set. Pull merges instead of rebasing."

    if [ -n "$signing_key" ]; then
        run git config --global gpg.format openpgp
        run git config --global gpg.program "$(command -v gpg)"
        run git config --global user.signingkey "$signing_key"
        run git config --global commit.gpgsign true
        success "Commits are signed with key '$signing_key'."
    fi

    if [ "$github_ssh" -eq 1 ]; then
        # Both addresses share one setting name, so the second one must be added, not set.
        run git config --global --replace-all url.git@github.com:.insteadOf https://github.com/
        run git config --global --add url.git@github.com:.insteadOf http://github.com/
        success "GitHub web addresses now use SSH."
    fi
    success "Installed: $(git --version)"
}

main "$@"
