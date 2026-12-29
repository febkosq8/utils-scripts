#!/bin/sh
# Installs Git if it is missing and sets the current user's name, email and preferences.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/git.sh | sh -s -- [--github-user <githubNameOrUrl>] [--git-name <gitName>] [--git-email <gitEmail>] [--git-gpg-signing-key <gpgKeyId>|--git-add-private-gpg-key <pathToPrivateGpgKey>] [--git-delete-gpg-key <gpgKeyId>] [--git-use-github-ssh] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.14.0'
title='Git setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Installs Git if it is missing and sets the current user'\''s name, email and preferences.'
usage='git.sh [--github-user <githubNameOrUrl>] [--git-name <gitName>] [--git-email <gitEmail>] [--git-gpg-signing-key <gpgKeyId>|--git-add-private-gpg-key <pathToPrivateGpgKey>] [--git-delete-gpg-key <gpgKeyId>] [--git-use-github-ssh] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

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

# Usage: signing_rows [KEY]. Prints the lines of gpg_rows for the private keys in the keyring, or only for KEY. That is anything gpg
# takes: an ID, a fingerprint or an email.
signing_rows() {
    gpg --batch --list-secret-keys --with-colons --with-keygrip ${1:+-- "$1"} 2>/dev/null </dev/null | gpg_rows
}

# Usage: signing_row KEY. Prints the line of the key that signs for KEY. When none can, it prints the first one, or nothing.
signing_row() {
    signing_rows "$1" | awk -F '\t' '
        NR == 1 { first = $0 }
        $2 == "ok" && $4 != "-" && found == "" { found = $0 }
        END { print (found == "" ? first : found) }'
}

# Usage: signing_problem ROW. Prints why the key in a line of gpg_rows cannot sign, or nothing when it can.
signing_problem() {
    printf '%s\n' "$1" | {
        IFS=$(printf '\t') read -r row_id row_state _ row_grips _
        case $row_state:$row_grips in
            ok:-) printf "The private part of GPG key '%s' that signs is not on this system.\n" "$row_id" ;;
            ok:*) ;;
            other:*) printf "GPG key '%s' has no part that can sign now.\n" "$row_id" ;;
            *) printf "GPG key '%s' is %s, so it cannot sign.\n" "$row_id" "$row_state" ;;
        esac
    }
}

check_signing_key() {
    key_row=$(signing_row "$1")
    if [ -n "$key_row" ]; then
        signing_problem "$key_row"
    else
        printf "Signing key '%s' is not on this system. To import it from a file, use --git-add-private-gpg-key <pathToPrivateGpgKey>.\n" "$1"
    fi
}

check_delete_key() {
    case $(signing_rows "$1" | wc -l | tr -d ' ') in
        0) printf "There is no private GPG key '%s' on this system.\n" "$1" ;;
        1) ;;
        *) printf "More than one GPG key fits '%s'. Give the ID of one key.\n" "$1" ;;
    esac
}

# Usage: is_deleted KEY_ID. Succeeds when this run deletes the key.
is_deleted() {
    [ -n "$1" ] || return 1
    case " $delete_keys " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

# Usage: ask_delete_keys KEY_ID... Asks for each key if it must go, and adds it to $delete_keys.
ask_delete_keys() {
    for key_id in "$@"; do
        key_name=$(printf '%s\n' "$keys_all" | awk -F '\t' -v id="$key_id" '$1 == id && !found++ { print $6 }')
        ask_yes "Also delete GPG key '$key_id' of '$key_name' from this machine? Without a copy it is gone for good. Old commits stay signed" n
        [ -z "$back" ] || return 0
        [ "$answer" -eq 0 ] || delete_keys="$delete_keys${delete_keys:+ }$key_id"
    done
}

# Usage: delete_key KEY_ID. Deletes both parts of the key from the keyring. When Git still names it as the signing key, that goes too.
delete_key() {
    key_set=$(git config --global user.signingkey 2>/dev/null) || key_set=
    key_used=
    [ -z "$key_set" ] || key_used=$(signing_row "$key_set" | cut -f 1)
    # Without questions, gpg only takes the full fingerprint.
    fingerprint=$(gpg --batch --list-secret-keys --with-colons -- "$1" 2>/dev/null </dev/null | awk -F: '$1 == "fpr" && !found++ { print $10 }')
    [ -n "$fingerprint" ] && run gpg --batch --yes --delete-secret-and-public-key "$fingerprint" </dev/null ||
        fail "Could not delete GPG key '$1'."
    [ "$key_used" != "$1" ] || run git config --global --unset-all user.signingkey
    success "GPG key '$1' is deleted from this machine."
}

# Asks which GPG key signs, or keeps what is set when this run asks nothing. Sets $signing_key, or $gpg_file for a new key. $signing is
# keep when the settings of Git must stay as they are, and off when Git must stop signing.
ask_signing_key() {
    signs_now=$(git config --global --bool commit.gpgsign 2>/dev/null) || :
    key_set='' key_now=none key_rows='' keys_listed=''
    if [ "$signs_now" = true ]; then
        sign_format=$(git config --global gpg.format 2>/dev/null) || sign_format=openpgp
        key_set=$(git config --global user.signingkey 2>/dev/null) || :
        # Without a key in the settings, Git signs with the one of the name and email.
        key_used=${key_set:-$default_name <$default_email>}
        debug "Git signs commits now, with key '$key_used' in the format '$sign_format'."
        if [ "$sign_format" != openpgp ]; then
            key_now=Keep
            key_rows="
Keep	The '$sign_format' key that Git signs with now"
        elif is_deleted "$(signing_row "$key_used" | cut -f 1)"; then
            debug "Git signs with a key that this run deletes, so it stops signing unless another key is chosen."
        else
            find_problem check_signing_key "$key_used"
            if [ -z "$problem" ]; then
                key_now=$(signing_row "$key_used" | cut -f 1)
            else
                warn "Git signs your commits now, but that cannot work. $problem"
                # Only another answer changes what is set.
                key_now=Keep
                key_rows="
Keep	The key that Git signs with now: '$key_used'"
            fi
        fi
    else
        debug "Git does not sign commits now."
    fi
    keys_all=$(signing_rows)
    while IFS= read -r key_row; do
        [ -n "$key_row" ] || continue
        problem=$(signing_problem "$key_row")
        if [ -n "$problem" ]; then
            debug "Not in the list: $problem"
        elif is_deleted "${key_row%%"$back_tab"*}"; then
            debug "Not in the list, as this run deletes it: '${key_row%%"$back_tab"*}'."
        else
            keys_listed="$keys_listed ${key_row%%"$back_tab"*}"
            key_rows="$key_rows
$(printf '%s\n' "$key_row" | cut -f 1,6)"
        fi
    done <<EOF
$keys_all
EOF
    problem=
    table_rows 'Key|Name' "-	-$key_rows
File	Import a private key from a file"
    choose "GPG key that signs your commits" "$key_now" "$(row_values)" "$table_head"
    case $answer in
        none) ;;
        Keep) signing=keep ;;
        file)
            install_gpg
            ask "Private GPG key file. Leave empty for none" '' check_gpg_file
            gpg_file=$answer
            if [ -n "$gpg_file" ]; then
                gpg_read_once "$gpg_file"
                [ -z "$problem" ] || fail "$problem"
            fi ;;
        "$key_now")
            # The setting stays as it was written, such as a fingerprint. Without one, the key gets its ID there, as the name or email can
            # change in this run.
            signing_key=${key_set:-$answer}
            can_ask || [ -z "$key_set" ] || signing=keep ;;
        *) signing_key=$answer ;;
    esac
    [ -z "$back" ] && [ -z "$signing$signing_key$gpg_file" ] || return 0
    [ "$signs_now" != true ] || signing=off
    # The IDs are plain words, so splitting them is safe.
    # shellcheck disable=SC2086
    ! can_ask || ask_delete_keys $keys_listed
}

# Usage: has_github_rule ADDRESS. Whether Git turns addresses that start with ADDRESS into SSH ones for GitHub.
has_github_rule() {
    git config --global --get-all url.git@github.com:.insteadOf 2>/dev/null | grep -Fxq -e "$1"
}

# Reads a key file only once, also when the user goes back.
gpg_read_once() {
    once 'gpg_id gpg_password gpg_expires gpg_mails gpg_name problem' gpg_read "$1"
}

# Installs GnuPG when it is missing, as only gpg can read a GPG key. The questions after it need what is in the key, so this cannot wait
# until the last one. The way back ends here then.
install_gpg() {
    ! gpg_ready || { debug "GnuPG is installed already."; return 0; }
    [ -z "$back_key" ] || log "GnuPG is missing, so it is installed now. After that, you cannot go back to an earlier question."
    back_end
    if ! command -v apt-get >/dev/null 2>&1 && command -v dnf >/dev/null 2>&1; then install_packages gnupg2; else install_packages gnupg; fi
    gpg_ready || fail "Could not install GnuPG. Install it by hand first."
}

# Asks for all that no option gave.
questions() {
    if [ -n "$ask_github" ]; then
        github_found_show
        ask_show=github_found_show
        ask_github_profile "$github_found" "$github_rows"
        [ -z "$back" ] || return 0
    fi
    from_github=$profile_name
    [ -z "$delete_keys" ] || from_flag "GPG key to delete" --git-delete-gpg-key "$delete_keys"
    # The key comes before the name and email, as it can have both.
    if [ -n "$gpg_file" ]; then
        [ ! -f "$gpg_file" ] || install_gpg
        gpg_read_once "$gpg_file"
        [ -z "$problem" ] || fail "$problem"
        # Only now is it sure that this is a file, and not the key itself.
        from_flag "GPG key that signs your commits" --git-add-private-gpg-key "$gpg_file"
    elif [ -n "$signing_key" ]; then
        from_flag "GPG key that signs your commits" --git-gpg-signing-key "$signing_key"
    else
        ask_signing_key
        [ -z "$back" ] || return 0
    fi
    [ -z "$signing_key" ] || IFS=$(printf '\t') read -r gpg_id _ _ _ gpg_mails gpg_name <<EOF
$(signing_row "$signing_key")
EOF
    [ -z "$gpg_id" ] || gpg_profile
    name_flag=--git-name email_flag=--git-email
    if [ -z "$from_github" ]; then
        default_name=${default_name:-$profile_name} default_email=${default_email:-$profile_email}
    elif [ -n "$github_given" ]; then
        [ -n "$git_name" ] || name_flag=--github-user
        if [ -z "$git_email" ]; then
            email_flag=--github-user
            # An email from the GPG key has a line of its own already.
            [ "$profile_email" = "$github_email" ] || email_flag=
        fi
        git_name=${git_name:-$profile_name} git_email=${git_email:-$profile_email}
        can_ask || log "Your commits get the name '$git_name' and the email '$git_email'."
    else
        default_name=$profile_name default_email=$profile_email
    fi
    # The name and email of another profile or key are no defaults.
    person="$github_user $gpg_id"
    if [ -n "$git_name" ]; then
        from_flag "Name for your commits" "$name_flag" "$git_name"
    else
        ask_about=$person
        ask "Name for your commits" "$default_name" check_git_name
        [ -z "$back" ] || return 0
        git_name=$answer
    fi
    if [ -z "$git_email" ]; then
        ask_about=$person
        ask_git_email "Email for your commits" "$default_email"
        [ -z "$back" ] || return 0
        git_email=$answer
    elif [ -n "$email_flag" ]; then
        from_flag "Email for your commits" "$email_flag" "$git_email"
    fi
    [ -z "$gpg_id" ] || gpg_mail_check
    if [ -n "$github_ssh" ]; then
        from_flag "Use SSH for every GitHub address" --git-use-github-ssh yes
    elif has_github_rule https://github.com/; then
        ask_yes "Keep using SSH for every GitHub address? Git uses your SSH key for that, which GitHub must know" y
        github_ssh=$answer
    else
        debug "Git has no setting yet that turns GitHub addresses into SSH ones."
        ask_yes "Use SSH for every GitHub address? Git then uses your SSH key, which GitHub must know" n
        github_ssh=$answer
    fi
}

main() {
    load_shared common.sh questions.sh keys.sh gpg.sh
    start_masked "$@"
    defaults=0
    github_user=
    git_name=
    git_email=
    signing_key=
    gpg_file=
    delete_keys=
    github_ssh=
    while [ $# -gt 0 ]; do
        case $1 in
            --github-user) [ $# -ge 2 ] || fail "--github-user needs a value."; github_user=$2; shift 2 ;;
            --git-name) [ $# -ge 2 ] || fail "--git-name needs a value."; git_name=$2; shift 2 ;;
            --git-email) [ $# -ge 2 ] || fail "--git-email needs a value."; git_email=$2; shift 2 ;;
            --git-gpg-signing-key) [ $# -ge 2 ] || fail "--git-gpg-signing-key needs a value."; signing_key=$2; shift 2 ;;
            --git-add-private-gpg-key) [ $# -ge 2 ] || fail "--git-add-private-gpg-key needs a value."; gpg_file=$2; shift 2 ;;
            --git-add-private-gpg-key=*) fail "Put a space, not =, between --git-add-private-gpg-key and the file." ;;
            --git-delete-gpg-key) [ $# -ge 2 ] || fail "--git-delete-gpg-key needs a value."; delete_keys=$2; shift 2 ;;
            --git-use-github-ssh) github_ssh=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *)
                # The unknown option can then be a line of the key.
                [ "$mask_on" -eq 0 ] || fail "The value of --git-add-private-gpg-key is not a file."
                fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done
    [ -z "$signing_key" ] || [ -z "$gpg_file" ] || fail "--git-gpg-signing-key and --git-add-private-gpg-key cannot be used together. Choose one."

    machine_start
    machine_no_sudo "changes your own settings"
    machine_installs git Git
    [ -z "$gpg_file" ] || machine_installs gpg GnuPG
    machine_end

    check_given check_github "$github_user"
    check_given check_git_name "$git_name"
    check_given check_git_email "$git_email"
    check_given check_signing_key "$signing_key"
    check_given check_delete_key "$delete_keys"
    # From here on it is the ID, also when an email or a fingerprint was given.
    [ -z "$delete_keys" ] || delete_keys=$(signing_rows "$delete_keys" | cut -f 1)
    default_name=$(git config --global user.name 2>/dev/null || true)
    default_email=$(git config --global user.email 2>/dev/null || true)
    debug "Git settings now: name $(quoted "$default_name"), email $(quoted "$default_email")."
    # The GitHub account fills in what no option gave.
    profile_name='' profile_email='' github_email='' github_given=$github_user ask_github=
    if [ -n "$github_user" ] && { [ -z "$git_name" ] || [ -z "$git_email" ]; }; then
        from_flag "GitHub profile to import" --github-user "$(github_name "$github_user")"
        github_profile "$(github_name "$github_user")"
        if [ -n "$problem" ]; then
            can_ask || fail "$problem"
            warn "$problem"
        fi
    elif can_ask && { [ -z "$git_name$default_name" ] || [ -z "$git_email$default_email" ]; }; then
        # The same places as in proxmox-container.sh: the GitHub user in the settings, or in the private email address of GitHub.
        github_now=$(github_name "$(git config --global github.user 2>/dev/null ||
            printf '%s\n' "$default_email" | sed -nE 's/^[0-9]+\+([A-Za-z0-9-]+)@users\.noreply\.github\.com$/\1/p')")
        ask_github=1 github_rows='' github_none=''
        if [ -n "$github_now" ]; then
            github_found=$github_now github_found_text="Found GitHub user '$github_now' in your Git settings."
        else
            find_github_user
        fi
    elif [ -n "$github_user" ]; then
        debug "The GitHub profile was not read, as options give the name and the email."
    elif can_ask; then
        debug "Not asked about a GitHub profile, as the name and the email are known already."
    else
        debug "No GitHub profile was read, as no option names one and this run asks nothing."
    fi
    gpg_id='' signing=''
    back_run questions 'github_user profile_name profile_email github_email signing_key gpg_file gpg_id signing default_name default_email
        git_name git_email github_ssh delete_keys'
    [ -z "$gpg_id" ] || ! is_deleted "$gpg_id" || fail "GPG key '$gpg_id' is the one to delete and the one that signs. Choose one of the two. Nothing was changed."
    debug "Name: $git_name. Email: $git_email. Signing key: ${signing_key:-${gpg_file:-$none_text}}. GitHub SSH: $github_ssh."

    command -v git >/dev/null 2>&1 || install_packages git

    run git config --global user.name "$git_name"
    run git config --global user.email "$git_email"
    pull_now=$(git config --global pull.rebase 2>/dev/null) || :
    if [ -z "$pull_now" ]; then
        run git config --global pull.rebase false
        success "Name and email set. Pull merges instead of rebasing."
    else
        success "Name and email set. Your own setting 'pull.rebase' stays '$pull_now'."
    fi

    if [ -n "$gpg_file" ]; then
        # With --batch, gpg never asks for the password of the key. A key that is there already is fine.
        run gpg --batch --import -- "$gpg_file" </dev/null || :
        [ -z "$(check_signing_key "$gpg_id")" ] || fail "gpg could not import GPG key '$gpg_id'. The lines above say why."
        signing_key=$gpg_id
        gpg_shown="'$gpg_name'"
        [ "$gpg_name" != - ] || gpg_shown=$none_text
        success "GPG key '$gpg_id' of $gpg_shown is in your keyring. End time of the key: '$gpg_expires'."
    fi
    if [ "$signing" = keep ]; then
        log "The signing settings of Git stay as they are."
    elif [ "$signing" = off ]; then
        run git config --global commit.gpgsign false
        success "Git no longer signs your commits."
    elif [ -n "$signing_key" ]; then
        run git config --global gpg.format openpgp
        gpg_program=$(git config --global gpg.program 2>/dev/null) || :
        if [ -z "$gpg_program" ]; then
            run git config --global gpg.program "$(command -v gpg)"
        else
            debug "The program that signs stays '$gpg_program', as it is set already."
        fi
        run git config --global user.signingkey "$signing_key"
        run git config --global commit.gpgsign true
        success "Commits are signed with key '$signing_key'."
        [ -z "$gpg_file" ] || [ "$gpg_password" = no ] ||
            log "The key has a password. gpg can only ask for it over SSH when your shell sets GPG_TTY, as the settings of shell-profile.sh do."
    else
        debug "No GPG key was chosen, and Git does not sign commits."
    fi
    for key_id in $delete_keys; do delete_key "$key_id"; done

    if [ "$github_ssh" -eq 1 ]; then
        # Both addresses share one setting name, together with any of your own, such as a short form. So they are added, not set.
        for web_address in https://github.com/ http://github.com/; do
            has_github_rule "$web_address" || run git config --global --add url.git@github.com:.insteadOf "$web_address"
        done
        success "GitHub web addresses now use SSH."
    elif has_github_rule https://github.com/; then
        # Only the two that this script adds. Your own short forms stay.
        for web_address in https://github.com/ http://github.com/; do
            ! has_github_rule "$web_address" ||
                run git config --global --unset-all url.git@github.com:.insteadOf "^$(printf '%s\n' "$web_address" | sed 's/\./\\./g')\$"
        done
        success "GitHub web addresses do not use SSH anymore."
    fi
    success "Installed: $(git --version)"
}

main "$@"
