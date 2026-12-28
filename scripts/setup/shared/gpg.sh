#!/bin/sh
# Reads private GPG keys, for signing Git commits. Needs common.sh and questions.sh.
# https://github.com/febkosq8/utils-scripts
# The scripts in scripts/setup load this file. It does nothing on its own.
# Version: 1.3.2
# shellcheck disable=SC2034,SC2154 # The script and the other shared files set or read these.

# Succeeds when all of gpg that these functions need is here.
gpg_ready() {
    command -v gpg >/dev/null 2>&1 && command -v gpg-agent >/dev/null 2>&1 && command -v gpgconf >/dev/null 2>&1
}

# Reads "gpg --with-colons --with-keygrip" and prints a line for each key, with tabs between: the ID, ok or why it cannot sign,
# the end time or -, the keygrips of the parts that can sign or -, the emails with spaces between or -, and the name or -.
# In a list of private keys, a part with # in field 15 is not here, so it cannot sign.
gpg_rows() {
    LC_ALL=C awk -F: '
        function put() {
            if (id != "") printf "%s\t%s\t%s\t%s\t%s\t%s\n", id, state, (ends == "" ? "-" : ends), (grips == "" ? "-" : grips), (mails == "" ? "-" : mails), (name == "" ? "-" : name)
        }
        $1 == "pub" || $1 == "sec" {
            put()
            id = $5; ends = $7; grips = mails = name = ""
            state = $2 == "r" ? "revoked" : $2 == "e" ? "expired" : $12 ~ /S/ ? "ok" : "other"
            signs = $12 ~ /s/ && $15 != "#"
        }
        $1 == "sub" || $1 == "ssb" { signs = $12 ~ /s/ && $2 !~ /^[re]/ && $15 != "#" }
        $1 == "grp" && signs { grips = grips (grips == "" ? "" : " ") $10 }
        $1 == "uid" && $2 !~ /^[re]/ {
            gsub(/\\x3a/, ":", $10)
            if (name == "") name = $10
            if (match($10, /<[^<> ]+>$/)) mails = mails (mails == "" ? "" : " ") substr($10, RSTART + 1, RLENGTH - 2)
        }
        END { put() }
    ' | LC_ALL=C sed "s/$(printf '\302')[$(printf '\200')-$(printf '\237')]//g"
}

# Reads a file of private-keys-v1.d, and prints yes when the key has a password or no when it has none. It prints nothing when
# there is no key in it, such as for one on a smart card. The key itself is never printed.
gpg_locked() {
    # A long line in the file can go on below.
    case $(LC_ALL=C tr -s '\n ' '  ' | LC_ALL=C grep -aoE 'shadowed-private-key|protection ?(4:)?none|protected-private-key|private-key') in
        *shadowed*) ;;
        *none*) echo no ;;
        *protected*) echo yes ;;
        *private*) echo no ;;
    esac
}

# Usage: gpg_time SECONDS. Prints the end time of a key.
gpg_time() {
    if [ "$1" = - ]; then echo never; else LC_ALL=C date -u -d "@$1" '+%d-%b-%Y %H:%M:%S UTC' 2>/dev/null || LC_ALL=C date -u -r "$1" '+%d-%b-%Y %H:%M:%S UTC'; fi
}

# Usage: gpg_file_look FILE. Prints the ID of the key in FILE, yes or no for a password, the end time, the emails and the name, with tabs
# between them. If the key cannot be used, it prints why and fails. It needs a shell of its own, as in $().
# gpg only shows all of this for a key it has, so the key goes into an empty keyring that is then removed.
gpg_file_look() {
    if [ ! -e "$1" ]; then
        echo "There is no such private GPG key file. Give the full path of the file, not the key itself."
        return 1
    elif [ ! -f "$1" ]; then
        printf "'%s' is not a normal file.\n" "$1"
        return 1
    elif [ ! -r "$1" ]; then
        printf "Could not read '%s'.\n" "$1"
        return 1
    elif ! gpg_ready; then
        echo "Reading a GPG key needs gpg. Install GnuPG first."
        return 1
    fi
    GNUPGHOME=$(mktemp -d)
    export GNUPGHOME
    trap 'gpgconf --kill gpg-agent >/dev/null 2>&1 || :; rm -rf "$GNUPGHOME"' 0
    trap_signals
    # With --batch, gpg never asks for the password of the key.
    gpg --batch --import <"$1" >/dev/null 2>&1 || :
    look_rows=$(gpg --batch --list-secret-keys --with-colons --with-keygrip 2>/dev/null </dev/null | gpg_rows)
    look_how='gpg --armor --export-secret-keys <gpgKeyId>'
    if [ -z "$look_rows" ]; then
        if [ -n "$(gpg --batch --list-keys --with-colons 2>/dev/null </dev/null | gpg_rows)" ]; then
            printf "'%s' is a public GPG key. Give the private one. This makes it: %s\n" "$1" "$look_how"
        else
            printf "'%s' has no GPG key that gpg can read.\n" "$1"
        fi
        return 1
    elif [ "$(printf '%s\n' "$look_rows" | wc -l)" -gt 1 ]; then
        printf "'%s' has more than one private GPG key. Give a file with only one. This makes it: %s\n" "$1" "$look_how"
        return 1
    fi
    IFS=$(printf '\t') read -r look_id look_state look_ends look_grips look_mails look_name <<EOF
$look_rows
EOF
    case $look_state in
        ok) ;;
        other) printf "GPG key '%s' in '%s' is not made for signing.\n" "$look_id" "$1"; return 1 ;;
        *) printf "GPG key '%s' in '%s' is %s, so it cannot sign.\n" "$look_id" "$1" "$look_state"; return 1 ;;
    esac
    look_locked=
    for look_grip in $look_grips; do
        [ ! -f "$GNUPGHOME/private-keys-v1.d/$look_grip.key" ] || look_locked=$(gpg_locked <"$GNUPGHOME/private-keys-v1.d/$look_grip.key")
        [ -z "$look_locked" ] || break
    done
    if [ -z "$look_locked" ]; then
        printf "'%s' does not have the part of GPG key '%s' that signs. It can be on a smart card.\n" "$1" "$look_id"
        return 1
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$look_id" "$look_locked" "$(gpg_time "$look_ends")" "$look_mails" "$look_name"
}

check_gpg_file() {
    [ -z "$1" ] || gpg_look=$(gpg_file_look "$1") || printf '%s\n' "$gpg_look"
}

# Usage: gpg_read FILE. Sets $gpg_id, $gpg_password (yes or no), $gpg_expires, $gpg_mails and $gpg_name. If the key is wrong, $problem
# says why.
gpg_read() {
    gpg_id='' problem='' gpg_bad=0
    busy_start 'Reading the GPG key...'
    gpg_look=$(gpg_file_look "$1") || gpg_bad=1
    busy_stop
    if [ "$gpg_bad" -eq 0 ]; then
        IFS=$(printf '\t') read -r gpg_id gpg_password gpg_expires gpg_mails gpg_name <<EOF
$gpg_look
EOF
        debug "GPG key '$gpg_id' can sign. It has a password: '$gpg_password'. Its end time: '$gpg_expires'. Its emails: $(quoted "${gpg_mails#-}")."
    else
        problem=${gpg_look:-Could not read the GPG key.}
    fi
}

# Prints the emails of the key that Git can use, each once and on a line of its own. The script itself has check_git_email.
# Read all of it: with head or grep -q, dash prints an error about the closed pipe.
gpg_emails() {
    [ -n "$gpg_id" ] || return 0
    printf '%s\n' "$gpg_mails" | tr ' ' '\n' | awk '!seen[tolower($0)]++' | while IFS= read -r look_mail; do
        [ -n "$(check_git_email "$look_mail")" ] || printf '%s\n' "$look_mail"
    done
}

# Usage: gpg_has_mail EMAIL. Succeeds when the key has this email.
gpg_has_mail() {
    gpg_emails | grep -Fxi -e "$1" >/dev/null
}

# Usage: ask_git_email QUESTION DEFAULT. Lists the emails of the GPG key and of GitHub, if there are any. A default from elsewhere
# gets a row too. What $ask_about says counts for both questions.
ask_git_email() {
    email_about=$ask_about
    email_rows=$({
        gpg_emails | awk '{ print $0 "\tGPG key" }'
        [ -z "$github_email" ] || printf '%s\t%s\n' "$github_email" "$github_email_from"
    } | awk -F '\t' -v now="$2" '
        { id = tolower($1) }
        id in from { from[id] = from[id] ", " $2; next }
        { row[++count] = id; from[id] = $2; email[id] = id == tolower(now) ? now : $1 }
        END {
            if (count && now != "" && !(tolower(now) in from)) print now "\tGit now"
            for (i = 1; i <= count; i++) print email[row[i]] "\t" from[row[i]]
        }')
    if [ -n "$email_rows" ] && can_ask; then
        table_rows 'Email|From' "$email_rows
Other	-"
        choose "$1" "$2" "$(row_values)" "$table_head"
        [ "$answer" = other ] || return 0
    fi
    ask_about=$email_about
    ask "$1" "$2" check_git_email
}

# Fills in $profile_name and $profile_email, which come from GitHub, with what is in the key. An email of GitHub that is not in the
# key is replaced, as GitHub then shows a signed commit as Unverified. The script itself has check_git_name and check_git_email.
gpg_profile() {
    if [ -z "$profile_name" ]; then
        # Such as: Name (comment) <email>
        profile_name=$(printf '%s\n' "$gpg_name" | sed 's/ *<[^<>]*>$//; s/ *(.*)$//; s/^-$//')
        case $profile_name in *@*) profile_name='' ;; esac
        find_problem check_git_name "$profile_name"
        [ -z "$problem" ] || profile_name=
        debug "Name from the GPG key: $(quoted "$profile_name")."
    fi
    gpg_mail=$(gpg_emails | sed -n 1p)
    debug "First email of the GPG key that Git can use: $(quoted "$gpg_mail"). Email from GitHub: $(quoted "$profile_email")."
    if [ -n "$gpg_mail" ] && ! gpg_has_mail "$profile_email"; then
        [ -z "$profile_email" ] || [ -n "$git_email" ] ||
            log "Git uses '$gpg_mail' from the GPG key. With '$profile_email', GitHub would show signed commits as Unverified."
        profile_email=$gpg_mail
    fi
    problem=
}

# Warns when $git_email is not in the key.
gpg_mail_check() {
    if gpg_has_mail "$git_email"; then
        debug "'$git_email' is in the GPG key, so GitHub can verify signed commits."
    else
        warn "'$git_email' is not in the GPG key, so GitHub shows signed commits as Unverified."
    fi
}

# The loader checks this last line, so a file that was cut off is never used.
# <--Febkosq8 gpg.sh - end-->
