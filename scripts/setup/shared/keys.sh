#!/bin/sh
# Reads SSH keys and names from GitHub, the web and this machine. Needs common.sh and questions.sh.
# https://github.com/febkosq8/utils-scripts
# The scripts in scripts/setup load this file. It does nothing on its own.
# Version: 1.11.0
# shellcheck disable=SC2034,SC2154 # The script and the other shared files set or read these.

# Usage: github_name VALUE. Prints the account name in a name or github.com address, or nothing if it is neither.
github_name() {
    LC_ALL=C
    name=$(printf '%s\n' "$1" | sed -E 's#^(https://)?(www\.)?github\.com/##; s#^@##; s#/$##; s#\.keys$##')
    case $name in ''|*[!A-Za-z0-9-]*|-*|*-|*--*) return 0 ;; esac
    [ "${#name}" -gt 39 ] || printf '%s\n' "$name"
}

check_github() {
    [ -z "$1" ] || [ -n "$(github_name "$1")" ] ||
        printf "Not a GitHub account: '%s'. Use a name such as your-name, or its https://github.com address.\n" "$1"
}

# Usage: github_profile ACCOUNT. Reads the public name and email of a GitHub account, for Git.
# They go into $profile_name and $profile_email. If it fails, $problem says why.
# The script itself has check_git_name and check_git_email, as their texts differ.
github_profile() {
    profile_dir=$(mktemp -d)
    : >"$profile_dir/answer"
    log "Reading the name and email of 'github.com/$1' for Git."
    show_command curl -q -s -g --proto '=https' --connect-timeout 10 --max-time 20 --max-filesize 65536 \
        -o "$profile_dir/answer" -w '%{http_code}' "https://api.github.com/users/$1"
    busy_start "Reading github.com/$1..."
    # Https only, no redirects, no settings from a .curlrc, and limits on time and size.
    code=$(ulimit -f 256; curl -q -s -g --proto '=https' --connect-timeout 10 --max-time 20 --max-filesize 65536 \
        -o "$profile_dir/answer" -w '%{http_code}' "https://api.github.com/users/$1" 2>/dev/null) || code="curl error $?"
    busy_stop
    debug "GitHub answered for '$1' with '$code'."
    # Without control characters: the one-byte ones, then the two-byte ones of UTF-8.
    profile=$(LC_ALL=C tr -d '\000-\037\177' <"$profile_dir/answer" | LC_ALL=C sed "s/$(printf '\302')[$(printf '\200')-$(printf '\237')]//g")
    rm -rf "$profile_dir"
    login=$(profile_field login)
    account_id=$(profile_field id)
    profile_name=$(profile_field name | sed 's/^ *//; s/ *$//')
    profile_email=$(profile_field email)
    # shortcut: a name with a JSON escape, such as \" or \u00e9, is not decoded. The login is used instead.
    case $profile_name in ''|*\\*) profile_name=$login ;; esac
    github_email_from='GitHub profile'
    [ -n "$profile_email" ] || github_email_from='GitHub, private'
    profile_email=${profile_email:-$account_id+$login@users.noreply.github.com}
    # A GPG key can replace $profile_email later.
    github_email=$profile_email
    find_problem check_git_name "$profile_name"
    [ -n "$problem" ] || find_problem check_git_email "$profile_email"
    [ "$code" = 200 ] && [ -n "$login" ] && [ "$(github_name "$login")" = "$login" ] || problem=odd
    case $account_id in ''|*[!0-9]*) problem=odd ;; esac
    case $profile_email in *\\*) problem=odd ;; esac
    if [ -z "$problem" ]; then
        [ "$profile_name" != "$login" ] || debug "The profile has no name that can be used, so the name is '$login'."
        [ "$github_email_from" = 'GitHub profile' ] || debug "The profile shows no email, so the private address of GitHub is used."
        return 0
    fi
    profile_name='' profile_email='' github_email=''
    case $code in
        404) problem="No GitHub user '$1'." ;;
        403|429) problem="GitHub refuses more reads for now, so '$1' was not read (HTTP '$code')." ;;
        curl*) problem="Could not reach GitHub to read '$1' ($code)." ;;
        200) problem="GitHub gave no usable name and email for '$1'." ;;
        *) problem="GitHub could not show '$1' (HTTP '$code')." ;;
    esac
}

# The same, but a script with a way back reads each account only once.
github_profile_once() {
    once 'login account_id profile_name profile_email github_email github_email_from problem' github_profile "$1"
}

# Asks if a GitHub profile fills in the name and email for Git, and which one, until one is read and agreed to or the answer is
# empty. The account goes into $github_user. This adds no SSH keys. Usage: ask_github_profile [ACCOUNT [ROWS]]. With an ACCOUNT, yes is
# the default, and so is that name. With ROWS, the name is picked from a table. Each row has an account, a tab and its SSH key files.
ask_github_profile() {
    github_default=${1-}
    if [ -n "$github_default" ]; then ask_yes "Import from your GitHub profile?" y; else ask_yes "Import from your GitHub profile?" n; fi
    [ "$answer" -eq 1 ] || return 0
    while :; do
        back_mark=$back_done
        answer=other
        if [ -n "${2-}" ]; then
            table_rows 'GitHub user|SSH key file' "$2
Other	-"
            choose "GitHub profile to import" "$github_default" "$(row_values)" "$table_head"
            # Other is for a name that is not in the table.
            github_default=
        fi
        [ "$answer" != other ] || ask "GitHub username" "$github_default" check_github
        [ -n "$answer" ] || return 0
        # A name that does not work or is refused is not offered again, and an empty answer then ends this.
        github_default=
        github_profile_once "$(github_name "$answer")"
        if [ -n "$problem" ]; then
            error "$problem"
            # An answer that did not work is not one to go back to.
            back_done=$back_mark
            continue
        fi
        profile_show
        ask_show=profile_show
        ask_yes "Use GitHub profile '$login'$(profile_named)?" y
        [ "$answer" -eq 0 ] || break
        # Nothing of a refused profile may stay.
        profile_name='' profile_email='' github_email=''
    done
    github_user=$login
}

# Prints what github_profile read.
profile_show() {
    success "Found GitHub profile '$login'. Name: '$profile_name', email: '$profile_email'."
}

# Prints the name in $profile_name in brackets, or nothing when the account has none. A long one is cut, so that the question fits 80
# columns.
profile_named() {
    [ "$profile_name" != "$login" ] || return 0
    # In bytes, as some shells count those. A letter of more than one byte is never cut in two.
    name_room=$((42 - ${#login}))
    if [ "$(printf '%s' "$profile_name" | wc -c)" -le "$name_room" ]; then
        printf ' (%s)' "$profile_name"
    elif [ "$name_room" -gt 6 ]; then
        printf ' (%s...)' "$(printf "%.$((name_room - 3))s" "$profile_name" |
            LC_ALL=C sed "s/[$(printf '\300')-$(printf '\377')][$(printf '\200')-$(printf '\277')]*\$//; s/ *\$//")"
    fi
}

# Usage: profile_field NAME. Prints a field of the GitHub answer in $profile, or nothing when it is null or missing.
# A quote inside a JSON text always has a backslash, so text in a profile cannot pass for a field.
profile_field() {
    printf '%s\n' "$profile" | LC_ALL=C sed -nE 's/.*[{,] *"'"$1"'" *: *("([^"\\]|\\.)*"|[0-9]+|null) *[,}].*/\1/p' |
        sed 's/^null$//; s/^"//; s/"$//'
}

# Takes only https, and no name or password.
check_url() {
    host=${1#*://}
    host=${host%%[/?#]*}
    case $1 in
        '') return 0 ;;
        *[[:space:]]*) echo "An address has no spaces." ;;
        *)
            case $host in *@*) echo "Leave the name and password out of the address."; return 0 ;; esac
            case $1 in https://*) ;; *) printf "Not an https address: '%s'. It must start with https://\n" "$1"; return 0 ;; esac
            [ "${#1}" -le 1000 ] && printf '%s\n' "$1" | LC_ALL=C grep -Eq \
                "^https://([A-Za-z0-9.-]+|\[[0-9A-Fa-f:.]+\])(:[0-9]{1,5})?([/?#][][A-Za-z0-9._~:/?#@!\$&'()*+,;=%-]*)?\$" ||
                printf "Not a valid address: '%s'. Use one such as https://example.com/keys.pub\n" "$1" ;;
    esac
}

# Usage: github_fetch NAME_OR_ADDRESS. Reads the public SSH keys of an account.
# The keys go into $github_keys and the name into $github. If it fails, both stay empty and $problem says why.
github_fetch() {
    github='' github_keys=''
    find_problem check_github "$1"
    [ -n "$1" ] && [ -z "$problem" ] || return 0
    name=$(github_name "$1")
    keys_fetch_once "https://github.com/$name.keys" "github.com/$name"
    [ "$curl_rc:$code" != 0:404 ] || problem="GitHub has no account called '$name'."
    [ -n "$fetched" ] || return 0
    keys_show
    github=$name github_keys=$fetched
}

# Usage: url_fetch ADDRESS. The same for a text file on the web, with $url_keys and $url. Redirects must stay on https.
url_fetch() {
    url='' url_keys=''
    find_problem check_url "$1"
    [ -n "$1" ] && [ -z "$problem" ] || return 0
    keys_fetch_once "$1" "$1" -L --max-redirs 5 --proto-redir '=https'
    [ -n "$fetched" ] || return 0
    keys_show
    url=$1 url_keys=$fetched
}

# The same as keys_fetch, but a script with a way back reads each address only once.
keys_fetch_once() {
    once 'fetched fetched_count fetch_prints fetch_bad fetch_site fetch_name code curl_rc problem' keys_fetch "$@"
}

# Prints the fingerprints of the keys that keys_fetch read.
keys_show() {
    [ -z "$say_off" ] || return 0
    [ "$fetch_bad" -eq 0 ] || warn "Left out '$fetch_bad' lines from '$fetch_site' that are not plain SSH keys."
    log "SSH keys from '$fetch_name'. Whoever holds one of them can log in:"
    printf '%s' "$fetch_prints"
}

# Usage: keys_fetch ADDRESS NAME [CURL_OPTION...]. Downloads public SSH keys, for keys_show.
# NAME is shown to the user, and becomes the comment of each key. The keys go into $fetched and their number into
# $fetched_count. If it fails, $fetched stays empty and $problem says why.
keys_fetch() {
    fetched='' code='' curl_rc=0
    fetch_url=$1 fetch_name=$2
    fetch_site=${1#https://}
    fetch_site=${fetch_site%%[/?#]*}
    shift 2
    if ! command -v curl >/dev/null 2>&1 || ! command -v ssh-keygen >/dev/null 2>&1; then
        problem="Reading keys from '$fetch_site' needs curl and ssh-keygen. Install them first."
        return 0
    fi
    fetch_dir=$(mktemp -d)
    : >"$fetch_dir/answer"
    log "Reading the SSH keys from '$fetch_name'."
    show_command curl -q -s -g --proto '=https' --connect-timeout 10 --max-time 20 --max-filesize 65536 "$@" \
        -o "$fetch_dir/answer" -w '%{http_code}' "$fetch_url"
    busy_start "Reading $fetch_site..."
    # These keys can log in, so: https only, no redirects unless asked for, no settings from a .curlrc, and limits on
    # time and size. Some curl versions only know the size up front, so ulimit also stops a file that keeps growing.
    code=$(ulimit -f 256; curl -q -s -g --proto '=https' --connect-timeout 10 --max-time 20 --max-filesize 65536 "$@" \
        -o "$fetch_dir/answer" -w '%{http_code}' "$fetch_url" 2>/dev/null) || curl_rc=$?
    busy_stop
    debug "'$fetch_site' answered with HTTP code '$code'. Exit code of curl: '$curl_rc'."
    case $curl_rc:$code in
        0:200) keys_read ;;
        0:404) problem="'$fetch_site' has no such file (HTTP 404). Check the address." ;;
        0:429|0:5??) problem="'$fetch_site' is busy or limits requests right now (HTTP '$code'). Try again later." ;;
        0:*) problem="'$fetch_site' gave an answer that is not keys (HTTP '$code')." ;;
        1:*) problem="'$fetch_site' redirects to an address that is not https. Nothing was read from there." ;;
        6:*) problem="Could not find '$fetch_site'. Check the address, the network and DNS." ;;
        7:*) problem="Could not connect to '$fetch_site'. Check the address and the network." ;;
        28:*) problem="'$fetch_site' did not answer in time. Try again later." ;;
        47:*) problem="'$fetch_site' redirects too many times." ;;
        51:*|60:*) problem="The certificate of '$fetch_site' is not valid, so its keys cannot be trusted." ;;
        63:*|153:*) problem="'$fetch_site' sent too much to be a list of keys." ;;
        *) problem="Could not read from '$fetch_site' (curl error '$curl_rc')." ;;
    esac
    rm -rf "$fetch_dir"
}

# Usage: public_keys_read_file FILE. Reads the public SSH keys in a file on this machine, for keys_show, with the same cleaning and test as
# keys from the web. The keys go into $fetched and their number into $fetched_count, and each keeps its comment. If it fails, $fetched
# stays empty and $problem says why. A check runs in a shell of its own, so there it can set say_off=1 first, to keep out debug lines.
public_keys_read_file() {
    fetched='' problem=''
    fetch_site=$1 fetch_name=$1
    if [ ! -f "$1" ]; then
        problem="'$1' does not exist or is not a file. Give the full path of a file on $this_machine."
        return 0
    elif ! command -v ssh-keygen >/dev/null 2>&1; then
        problem="Reading the keys in '$1' needs ssh-keygen. Install it first."
        return 0
    fi
    fetch_dir=$(mktemp -d)
    if ! (head -c 65537 <"$1" >"$fetch_dir/answer") 2>/dev/null; then
        problem="Could not read '$1'."
    elif [ "$(wc -c <"$fetch_dir/answer")" -gt 65536 ]; then
        problem="'$1' is over 64 KB. That is too big for a list of public SSH keys."
    else
        keys_read own_comments
        case $fetch_kind in
            private) problem="There is a private key in '$1'. Give the file with the public key. Its name often ends in .pub." ;;
            odd) problem="'$1' has no plain SSH public keys. A key with options in front of it, such as from=, does not count." ;;
            none) problem="'$1' has no SSH public keys." ;;
        esac
    fi
    rm -rf "$fetch_dir"
}

# Usage: keys_read [own_comments]. Keeps only plain public keys from the answer, without options. The comment of a key becomes the name of
# its source, or stays with own_comments. If it fails, $problem says why and $fetch_kind is private, odd or none.
keys_read() {
    fetch_kind=
    if [ "$(wc -c <"$fetch_dir/answer")" -gt 65536 ]; then
        problem="'$fetch_site' sent too much to be a list of keys."
        return 0
    fi
    # Files made on Windows can start with a byte order mark, and end their lines with a carriage return.
    LC_ALL=C tr -d '\r' <"$fetch_dir/answer" | LC_ALL=C sed "1s/^$(printf '\357\273\277')//" >"$fetch_dir/lines"
    if LC_ALL=C grep -Eq 'BEGIN .*PRIVATE KEY|PRIVATE KEY FILE FORMAT|^PuTTY-User-Key-File' "$fetch_dir/lines"; then
        fetch_kind=private
        problem="There is a private key in '$fetch_name'. Nothing from it was used. Others may have read that key, so stop using it, and give the address of the public key."
        return 0
    fi
    : >"$fetch_dir/keys"
    fetch_bad=0
    fetch_prints=
    while read -r type key comment || [ -n "$type" ]; do
        case $type in
            ''|'#'*) continue ;;
            ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com) ;;
            *) key= ;;
        esac
        case $key in ''|*[!A-Za-z0-9+/=]*) fetch_bad=$((fetch_bad + 1)); continue ;; esac
        [ -n "${1-}" ] && [ -n "$comment" ] || comment=$fetch_name
        printf '%s %s %s\n' "$type" "$key" "$comment" >"$fetch_dir/key"
        if ! print=$(ssh-keygen -l -f "$fetch_dir/key" 2>/dev/null </dev/null); then
            fetch_bad=$((fetch_bad + 1))
        elif ! grep -Fq -e "$type $key " "$fetch_dir/keys"; then
            cat "$fetch_dir/key" >>"$fetch_dir/keys"
            fetch_prints="$fetch_prints$(printf '%s\n' "$print" | awk '{ printf "  %-22s %s", type, $2 }' type="$type")
"
        fi
    done <"$fetch_dir/lines"
    if [ ! -s "$fetch_dir/keys" ]; then
        fetch_kind=odd problem="'$fetch_site' gave an answer that is not keys."
        [ "$fetch_bad" -gt 0 ] || fetch_kind=none problem="'$fetch_name' has no SSH keys."
        return 0
    fi
    fetched=$(cat "$fetch_dir/keys")
    fetched_count=$(wc -l <"$fetch_dir/keys" | tr -d ' ')
    debug "Different SSH keys that can be used: '$fetched_count'. Lines left out: '$fetch_bad'."
}

# Usage: ask_keys FETCH QUESTION CHECK [DEFAULT]. FETCH is github_fetch or url_fetch. Asks until the keys are read and agreed to.
# An empty answer adds none. With a DEFAULT, Enter takes that instead, but only the first time.
ask_keys() {
    keys_default=${4-}
    while :; do
        # Without a value, this forgets the keys that were read but not agreed to.
        "$1" ''
        back_mark=$back_done
        if [ -n "$keys_default" ]; then ask "$2" "$keys_default" "$3"; else ask "$2. Leave empty for none" '' "$3"; fi
        keys_default=
        [ -n "$answer" ] || return 0
        "$1" "$answer"
        if [ -n "$problem" ]; then
            error "$problem"
            back_done=$back_mark
            continue
        fi
        ask_keys_add
        [ "$answer" -eq 0 ] || return 0
    done
}

# Asks if the keys that were just read should be added.
ask_keys_add() {
    ask_show=keys_show
    if [ "$fetched_count" -eq 1 ]; then
        ask_yes "Add this SSH key from '$fetch_name'?" n
    else
        ask_yes "Add these '$fetched_count' SSH keys from '$fetch_name'?" n
    fi
}

# Checks the name of a user to create or update. docker.sh and remote-desktop.sh have a check_user with other rules.
check_new_user() {
    if [ -z "$1" ]; then
        echo "Give the user to create, such as alex.$(can_ask || echo ' The option is --user <userName>.')"
    elif [ "$1" = root ]; then
        echo "Choose a user other than root."
    elif ! printf '%s\n' "$1" | grep -Eq '^[a-z_][a-z0-9_-]{0,31}$'; then
        printf "Not a valid user name: '%s'. Use up to 32 lowercase letters, digits, - and _, starting with a letter.\n" "$1"
    # Such as games and sudo. A person cannot use those. Proxmox and Ubuntu both come from Debian, so they share these names.
    elif { getent passwd; getent group; } | awk -F: -v name="$1" '$1 == name && ($3 < 1000 || $3 >= 60000) { found = 1 } END { exit !found }'; then
        printf "The system itself uses the name '%s'. Choose another.\n" "$1"
    fi
}

# Usage: private_key_read FILE DIR. Copies a private SSH key to DIR/key, and prints what is wrong with it, or nothing.
# DIR also gets its name in ~/.ssh (name), its type and fingerprint (print) and its public part (pub). The last two can
# stay empty when the key has a passphrase. No text here repeats a line of the key, also when it was given as FILE.
private_key_read() {
    if ! command -v ssh-keygen >/dev/null 2>&1; then
        echo "Reading a private SSH key needs ssh-keygen. Install it first."
        return 0
    elif [ ! -e "$1" ]; then
        echo "There is no such private key file. Give the full path of the file, not the key itself."
        return 0
    elif [ ! -f "$1" ]; then
        printf "'%s' is not a normal file.\n" "$1"
        return 0
    fi
    # ssh-keygen refuses a key that others can read, and also looks at FILE.pub. So it only gets this copy.
    if ! (umask 077 && head -c 65537 <"$1" >"$2/key") 2>/dev/null; then
        printf "Could not read '%s'.\n" "$1"
        return 0
    elif [ "$(wc -c <"$2/key")" -gt 65536 ]; then
        printf "'%s' is over 64 KB. That is too big for a private SSH key.\n" "$1"
        return 0
    elif LC_ALL=C grep -Eq '^(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' "$2/key"; then
        printf "'%s' is a public key. Give the private one. Its name does not end in .pub.\n" "$1"
        return 0
    fi
    # The empty passphrase stops ssh-keygen from asking for one.
    if ! head -n 1 "$2/key" | LC_ALL=C grep -Eq '^-----BEGIN ([A-Z]+ )?PRIVATE KEY-----' ||
        { ! ssh-keygen -y -P '' -f "$2/key" >"$2/made" 2>"$2/error" </dev/null && ! grep -q passphrase "$2/error"; }; then
        printf "'%s' is not a private SSH key that ssh can read.\n" "$1"
        return 0
    fi
    key_print=$(ssh-keygen -l -f "$2/key" 2>/dev/null </dev/null | awk '{ print $NF, $2 }')
    # An old kind of file with a passphrase only shows its type, in the first line.
    case ${key_print:-$(head -n 1 "$2/key")} in
        '(ED25519) '*) echo id_ed25519 ;;
        '(ECDSA) '*|*'BEGIN EC '*) echo id_ecdsa ;;
        '(RSA) '*|*'BEGIN RSA '*) echo id_rsa ;;
        '(ED25519-SK) '*) echo id_ed25519_sk ;;
        '(ECDSA-SK) '*) echo id_ecdsa_sk ;;
    esac >"$2/name"
    if [ ! -s "$2/name" ]; then
        printf "The type of the key in '%s' is not known. Only ED25519, ECDSA and RSA keys work. If it has a passphrase, this may help: ssh-keygen -p -f <pathToPrivateKey>\n" "$1"
        return 0
    fi
    printf '%s' "$key_print" >"$2/print"
    # FILE.pub also has the comment. Only its first key is used, and only when it is the same key.
    : >"$2/pub"
    [ ! -f "$1.pub" ] || head -c 65536 <"$1.pub" 2>/dev/null | LC_ALL=C grep -E '^(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' | head -n 1 >"$2/pub"
    [ -n "$key_print" ] && [ "$(ssh-keygen -l -f "$2/pub" 2>/dev/null </dev/null | awk '{ print $NF, $2 }')" = "$key_print" ] ||
        cat "$2/made" >"$2/pub"
}

# Usage: start_masked "$@". Runs state_start, which writes all options to the state file. When the value for a private key
# is not a file, it can be the key itself. Without quotes, a key is many values. So then no later value is written either.
start_masked() {
    mask_left=$#
    mask_prev=
    mask_on=0
    while [ "$mask_left" -gt 0 ]; do
        mask_arg=$1
        shift
        case $mask_prev in --add-private-ssh-key|--git-add-private-gpg-key) [ -e "$mask_arg" ] || mask_on=1 ;; esac
        case $mask_on:$mask_prev:$mask_arg in
            *:*:--add-private-ssh-key=*|*:*:--git-add-private-gpg-key=*) mask_on=1; set -- "$@" "${mask_arg%%=*}=[not a file]" ;;
            0:*|1:--state-dir:*|1:*:--[a-z]*) set -- "$@" "$mask_arg" ;;
            *) set -- "$@" '[not a file]' ;;
        esac
        mask_prev=$mask_arg
        mask_left=$((mask_left - 1))
    done
    state_start "$@"
}

# Call it through find_problem, which runs it in a shell of its own. So the copy is gone when it ends.
check_private_key() {
    [ -n "$1" ] || return 0
    key_dir=$(mktemp -d)
    trap 'rm -rf "$key_dir"' 0
    trap_signals
    private_key_read "$1" "$key_dir"
}

# Usage: private_keys_read PATHS DIR. Reads each key of PATHS, one per line, into a folder of its own in DIR, such as
# DIR/id_ed25519, with its path in the file path. If one is wrong, or two have the same type, $problem says so.
private_keys_read() {
    problem=
    while IFS= read -r key_path; do
        [ -n "$key_path" ] || continue
        case $key_path in *[[:cntrl:]]*) problem="Use plain text only for the private key file."; return 0 ;; esac
        mkdir "$2/new"
        problem=$(private_key_read "$key_path" "$2/new")
        [ -z "$problem" ] || return 0
        key_name=$(cat "$2/new/name")
        if [ -e "$2/$key_name" ]; then
            problem="'$(cat "$2/$key_name/path")' and '$key_path' have the same type, so both would be '~/.ssh/$key_name'. Choose one of them."
            return 0
        fi
        printf '%s\n' "$key_path" >"$2/new/path"
        mv "$2/new" "$2/$key_name"
    done <<EOF
$1
EOF
}

# Usage: root_login_key FILE DIR. DIR is what private_key_read made of FILE. Prints yes when the key can log in to this
# machine as root, or unknown when a passphrase hides that. ssh-keygen also reads lines with options, such as from=. A key that only
# runs a command does not count.
root_login_key() {
    key_sum=$(awk '{ print $2 }' "$2/print")
    key_known=$key_sum
    # This FILE.pub could belong to another key. So it can only show that root is at risk, not that root is safe.
    [ -n "$key_sum" ] || [ ! -f "$1.pub" ] || key_sum=$(ssh-keygen -l -f "$1.pub" 2>/dev/null </dev/null | awk '{ print $2; exit }')
    [ -n "$key_sum" ] || { echo unknown; return 0; }
    # On Proxmox, authorized_keys is a link to a file that the whole cluster shares.
    if login_key_lines root | ssh-keygen -l -f - 2>/dev/null | awk '{ print $2 }' | grep -Fxq -e "$key_sum"; then
        echo yes
    elif [ -z "$key_known" ]; then
        echo unknown
    fi
}

# Usage: private_keys_look PATHS. Prints what is wrong with the keys and fails, or prints what the user should know.
# Like check_private_key, it needs a shell of its own.
private_keys_look() {
    key_dir=$(mktemp -d)
    trap 'rm -rf "$key_dir"' 0
    trap_signals
    private_keys_read "$1" "$key_dir"
    [ -z "$problem" ] || { printf '%s\n' "$problem"; exit 1; }
    for key_part in "$key_dir"/id_*; do
        [ -d "$key_part" ] || continue
        key_path=$(cat "$key_part/path")
        case $(root_login_key "$key_path" "$key_part") in
            yes) printf "'%s' can log in to %s as root. Whoever gets the copy then controls it.\n" "$key_path" "$this_machine" ;;
            unknown) printf "The passphrase of '%s' hides its public key. So it could not be checked if it can log in to %s as root.\n" "$key_path" "$this_machine" ;;
        esac
    done
}

# Usage: private_keys_check PATHS. Warns about a key that can log in as root. If a key is wrong, $problem says why.
private_keys_check() {
    problem='' key_bad=0
    busy_start 'Checking the private SSH keys...'
    key_notes=$(private_keys_look "$1") || key_bad=1
    busy_stop
    if [ "$key_bad" -eq 0 ]; then
        [ -z "$key_notes" ] || printf '%s\n' "$key_notes" | while IFS= read -r key_note; do warn "$key_note"; done
        [ -z "$1" ] || debug "Private SSH keys that can be used: $(quoted "$1")."
        [ -z "$1" ] || [ -n "$key_notes" ] || debug "None of them can log in to $this_machine as root."
    else
        problem=${key_notes:-Could not read the private keys.}
    fi
}

# Looks for private keys in the ~/.ssh of root and each login user. Prints the path, the public key and a note of each key, with tabs
# between them. It needs a shell of its own too.
private_keys_find() {
    key_dir=$(mktemp -d)
    trap 'rm -rf "$key_dir"' 0
    trap_signals
    for key_user in root $(login_users | grep -vx root); do
        key_home=$(home_of "$key_user")
        # A link could lead to the keys of someone else.
        [ -n "$key_home" ] && [ ! -L "$key_home/.ssh" ] || continue
        for key_path in "$key_home"/.ssh/* "$key_home"/.ssh/.[!.]*; do
            case $key_path in *[[:cntrl:]]*|*.pub) continue ;; esac
            [ -f "$key_path" ] && [ ! -L "$key_path" ] || continue
            rm -rf "$key_dir/new"
            mkdir "$key_dir/new"
            [ -z "$(private_key_read "$key_path" "$key_dir/new")" ] || continue
            # The comment is text from someone else, so only plain characters stay. A key loses its middle, so
            # that it fits next to its comment in 80 columns. All ED25519 keys start the same, so the end tells them apart.
            key_text=$(LC_ALL=C tr -cd '\n\40-\176' <"$key_dir/new/pub" | awk 'NR == 1 {
                key = $2
                if (length(key) > 40) key = substr(key, 1, 20) "..." substr(key, length(key) - 15)
                note = $0
                sub(/^[^ ]+ +[^ ]+ */, "", note)
                print $1, key, substr(note, 1, 60)
            }')
            [ -n "$key_text" ] || key_text=$(cat "$key_dir/new/print")
            [ -n "$key_text" ] || key_text=$(cat "$key_dir/new/name")
            key_note=
            [ "$(root_login_key "$key_path" "$key_dir/new")" != yes ] || key_note='can log in as root'
            # Without a passphrase, ssh-keygen could make the public key.
            [ -s "$key_dir/new/made" ] || key_note="$key_note${key_note:+, }has a passphrase"
            printf '%s\t%s\t%s\n' "$key_path" "$key_text" "$key_note"
        done
    done
}

# Sets $keys_found to what private_keys_find prints. It looks only once, as a question can come again. A key that is gone by the time
# it is chosen gives an error then, and the path of a new one can be typed.
private_keys_find_once() {
    [ -z "${keys_found+set}" ] || return 0
    log "Looking for private SSH keys of the users on $this_machine."
    busy_start 'Looking for keys...'
    keys_found=$(private_keys_find)
    busy_stop
    debug "Looked in the .ssh folders of 'root' and $(quoted "$(login_users | grep -vx root)"), without links and .pub files."
    debug "Private SSH keys found: $(quoted "$(printf '%s\n' "$keys_found" | cut -f 1)")."
}

# Usage: ask_private_keys USER [FOLDER]. Asks which private keys USER gets. Their paths go into $private_keys, one per line. FOLDER is the
# ~/.ssh of USER on this machine. The keys in it are left out, as USER has them already. A user in a container has no folder here. Without
# a key to offer, it asks nothing.
ask_private_keys() {
    [ -z "$back" ] || return 0
    if can_ask; then
        private_keys_find_once
        keys_offered=$(printf '%s\n' "$keys_found" | own_folder="${2:+$2/}" awk 'ENVIRON["own_folder"] == "" || index($0, ENVIRON["own_folder"]) != 1')
        if [ -z "$keys_offered" ]; then
            keys_none="the users on $this_machine have none"
            [ -z "$keys_found" ] || keys_none="the only ones on $this_machine are those that '$1' has already"
            log "No private SSH key to copy to '$1': $keys_none. To give a key file, use --add-private-ssh-key <pathToPrivateKey>."
            return 0
        fi
    fi
    ask_yes "Copy private SSH keys from $this_machine to '$1'?" n
    [ "$answer" -eq 1 ] || return 0
    while :; do
        private_keys=
        table_rows 'Key|File|Public key' "$(printf '%s\n' "$keys_offered" | awk -F '\t' '{ print "key" NR "\t" $1 ($3 == "" ? "" : " (" $3 ")") "\t" $2 }')
file	Another file	-"
        tick "Private SSH keys to copy to '$1', one of each type" '' "$table_body" check_anything "$table_head"
        for key_choice in $answer; do
            if [ "$key_choice" = file ]; then
                ask "Private SSH key file. Leave empty for none" '' check_private_key
            else
                answer=$(printf '%s\n' "$keys_offered" | cut -f 1 | sed -n "${key_choice#key}p")
            fi
            [ -z "$answer" ] || private_keys="$private_keys${private_keys:+
}$answer"
        done
        private_keys_check "$private_keys"
        [ -n "$problem" ] || return 0
        error "$problem"
    done
}

# The loader checks this last line, so a file that was cut off is never used.
# <--Febkosq8 keys.sh - end-->
