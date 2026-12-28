#!/bin/sh
# Reads SSH keys and names from GitHub, the web and this machine. Needs common.sh and questions.sh.
# https://github.com/febkosq8/utils-scripts
# The scripts in scripts/setup load this file. It does nothing on its own.
# Version: 1.12.3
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

# Usage: gpg_as USER COMMAND... Runs a command as USER of this machine, with the home folder and the keyring of USER. Only root can do that
# for someone else, so without root USER is the one who runs this script.
gpg_as() {
    gpg_owner=$1
    shift
    set -- env -u GNUPGHOME HOME="$(home_of "$gpg_owner")" "$@"
    if [ "$gpg_owner" = root ] || [ "$(id -u)" -ne 0 ]; then "$@"; else runuser -u "$gpg_owner" -- "$@"; fi
}

# Usage: git_github_user USER. Prints the GitHub user in the Git settings of USER of this machine, or nothing.
git_github_user() {
    command -v git >/dev/null 2>&1 || return 0
    (
        cd /
        gpg_as "$1" git config --global --get github.user ||
            gpg_as "$1" git config --global --get user.email | sed -nE 's/^[0-9]+\+([A-Za-z0-9-]+)@users\.noreply\.github\.com$/\1/p'
    ) 2>/dev/null </dev/null | head -n 1
}

# Usage: ssh_github COMMAND FILE. Gives COMMAND, such as show_read or exec, the command that asks GitHub whose private SSH key FILE is.
# ssh tries only this key, as a config file could name others. It asks nothing, leaves nothing in known_hosts, and uses no agent, as
# that can have the keys of another machine. With no shared connection, nothing stays open.
# shortcut: ssh gives a % in the file name a meaning of its own, so such a key gets no answer. Give ssh a link to it if someone has one.
ssh_github() {
    "$1" timeout 10 ssh -F none -i "$2" -o IdentitiesOnly=yes -T -n -a -x -S none -o BatchMode=yes -o ConnectTimeout=5 \
        -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o IdentityAgent=none -o LogLevel=ERROR git@github.com
}

# Usage: github_keys_ask PATHS. Asks GitHub about each private SSH key of PATHS, one per line, up to 10 at the same time, as GitHub can
# refuse more. Prints the path, the GitHub user or nothing, and the result of each, with tabs between them. It needs a shell of its own.
github_keys_ask() {
    reply_dir=$(mktemp -d)
    reply_pids=
    # shellcheck disable=SC2086 # One word for each process.
    trap 'kill $reply_pids 2>/dev/null || :; rm -rf "$reply_dir"' 0
    trap_signals
    reply_no=0
    while IFS= read -r key_path; do
        reply_no=$((reply_no + 1))
        # With exec, the kill above reaches timeout, which passes it on to ssh. The pipes to the state file must not stay open there.
        ssh_github exec "$key_path" >"$reply_dir/$reply_no" 2>&1 </dev/null 3>&- 4>&- &
        reply_pids="$reply_pids $!"
        [ "$((reply_no % 10))" -ne 0 ] || { wait; reply_pids=; }
    done <<EOF
$1
EOF
    # GitHub gives no shell, so ssh always fails here. The answer is in its text.
    wait
    reply_pids='' reply_no=0
    while IFS= read -r key_path; do
        reply_no=$((reply_no + 1))
        reply=$(cat "$reply_dir/$reply_no")
        # The name of a deploy key has a slash in it, so it does not count.
        reply_user=$(github_name "$(printf '%s\n' "$reply" | sed -n 's/^Hi \([A-Za-z0-9-]*\)! .*/\1/p' | head -n 1)")
        case $reply_user:$reply in
            :*'Hi '*/*'!'*) reply='a deploy key of a repository' ;;
            :*'UNPROTECTED PRIVATE KEY'*) reply='not used by ssh because other users can read the file' ;;
            :*'Permission denied'*) reply='not known to GitHub' ;;
            :*) reply='no answer from GitHub' ;;
            *) reply="GitHub user '$reply_user'" ;;
        esac
        printf '%s\t%s\t%s\n' "$key_path" "$reply_user" "$reply"
    done <<EOF
$1
EOF
}

# Asks GitHub whose private SSH keys are on this machine, for the same keys that ask_private_keys lists. Sets $github_found to the first
# GitHub user, or to nothing. $github_rows gets a row for each GitHub user, with a tab and the key files, and $github_none a line that
# says why there is none.
ssh_github_user() {
    github_found='' github_rows='' github_none='' github_said='' github_ask=''
    command -v ssh >/dev/null 2>&1 || { debug "There is no ssh on $this_machine, so GitHub is not asked whose SSH keys are there."; return 0; }
    private_keys_find_once
    if [ -z "$keys_found" ]; then
        debug "There is no private SSH key on $this_machine, so GitHub is not asked."
        return 0
    fi
    while IFS= read -r key_path; do
        case $key_path in
            *'has a passphrase')
                github_said="$github_said${key_path%%"$back_tab"*}$back_tab${back_tab}not asked because of its passphrase$back_nl" ;;
            *) github_ask="$github_ask${github_ask:+$back_nl}${key_path%%"$back_tab"*}" ;;
        esac
    done <<EOF
$keys_found
EOF
    if [ -n "$github_ask" ]; then
        debug "Asking GitHub which account each private SSH key on $this_machine belongs to, up to 10 at the same time."
        while IFS= read -r key_path; do ssh_github show_read "$key_path"; done <<EOF
$github_ask
EOF
        busy_start 'Asking GitHub whose SSH keys these are...'
        github_said=$github_said$(github_keys_ask "$github_ask")
        busy_stop
    fi
    github_said=${github_said%"$back_nl"}
    while IFS= read -r key_path; do
        debug "SSH key '${key_path%%"$back_tab"*}': ${key_path##*"$back_tab"}."
    done <<EOF
$github_said
EOF
    github_rows=$(printf '%s\n' "$github_said" | awk -F '\t' '
        $2 == "" { next }
        !($2 in files) { user[++n] = $2; files[$2] = $1; next }
        { files[$2] = files[$2] ", " $1 }
        END { for (i = 1; i <= n; i++) print user[i] "\t" files[user[i]] }')
    github_found=${github_rows%%"$back_tab"*}
    [ -n "$github_found" ] ||
        github_none="GitHub gave no user name for the private SSH keys on $this_machine: $(printf '%s\n' "$github_said" | awk -F '\t' '
            !($3 in count) { why[++n] = $3 }
            { count[$3]++ }
            END { for (i = 1; i <= n; i++) printf "%s\047%d\047 %s", (i > 1 ? ", " : ""), count[why[i]], why[i] }')."
}

# Looks for a GitHub user name on this machine, as a default that the user can change. The SSH keys come first, then the Git settings of
# root and of each login user, where the first name counts. Without root it only reads the settings of the user who runs this. Sets
# $github_found to the name, or to nothing, and $github_found_text to where it is from. $github_rows stays only when there are several to
# pick from. It never reads a token, and goes on without GitHub when there is no network.
find_github_user() {
    ssh_github_user
    case $github_rows in
        *"$back_nl"*)
            github_found_text="Found '$(printf '%s\n' "$github_rows" | wc -l | tr -d ' ')' GitHub users, as GitHub knows several SSH keys on $this_machine."
            return 0 ;;
        ?*)
            github_files=$(printf '%s\n' "${github_rows#*"$back_tab"}" | sed "s/, /', '/g")
            github_found_text="Found GitHub user '$github_found', as GitHub knows an SSH key on $this_machine: '$github_files'."
            github_rows=
            return 0 ;;
    esac
    github_owners=$(id -un)
    [ "$(id -u)" -ne 0 ] || github_owners="root $(login_users | grep -vx root)"
    for github_owner in $github_owners; do
        github_found=$(github_name "$(git_github_user "$github_owner")")
        github_found_text="Found GitHub user '$github_found' in the Git settings of user '$github_owner' on $this_machine."
        debug "Next place, the Git settings of user '$github_owner': found $(quoted "$github_found")."
        [ -z "$github_found" ] || return 0
    done
}

# Says where the default of find_github_user is from, and why no SSH key gave one.
github_found_show() {
    [ -z "$github_none" ] || log "$github_none"
    [ -z "$github_found" ] || log "$github_found_text"
}

# Usage: github_fetch NAME_OR_ADDRESS. Reads the public SSH keys of an account.
# The keys go into $github_keys, the same ones for key_table into $github_notes and the name into $github. If it fails, all stay empty and
# $problem says why.
github_fetch() {
    github='' github_keys='' github_notes=''
    find_problem check_github "$1"
    [ -n "$1" ] && [ -z "$problem" ] || return 0
    name=$(github_name "$1")
    keys_fetch_once "https://github.com/$name.keys" "github.com/$name"
    [ "$curl_rc:$code" != 0:404 ] || problem="GitHub has no account called '$name'."
    [ -n "$fetched" ] || return 0
    keys_show
    github=$name github_keys=$fetched github_notes=$fetched_notes
}

# Usage: url_fetch ADDRESS. The same for a text file on the web, with $url_keys, $url_notes and $url. Redirects must stay on https.
url_fetch() {
    url='' url_keys='' url_notes=''
    find_problem check_url "$1"
    [ -n "$1" ] && [ -z "$problem" ] || return 0
    keys_fetch_once "$1" "$1" -L --max-redirs 5 --proto-redir '=https'
    [ -n "$fetched" ] || return 0
    keys_show
    url=$1 url_keys=$fetched url_notes=$fetched_notes
}

# The same as keys_fetch, but a script with a way back reads each address only once.
keys_fetch_once() {
    once 'fetched fetched_notes fetched_count fetch_bad fetch_site fetch_name code curl_rc problem' keys_fetch "$@"
}

# Says how many keys keys_fetch read. The keys themselves are in the table of key_table, with those of the other sources.
keys_show() {
    [ -z "$say_off" ] || return 0
    [ "$fetch_bad" -eq 0 ] || warn "Left out '$fetch_bad' lines from '$fetch_site' that are not plain SSH keys."
    log "SSH keys found at '$fetch_name': '$fetched_count'."
}

# awk functions for a line of authorized_keys. key_parse(LINE) returns 1 when LINE has a key, and sets key_type, key_data, key_note and
# key_options, which is what stands in front of the key, such as from="10.0.0.1". A quoted value there can have spaces, or text that looks
# like a key. short_key(DATA) leaves out the middle of a key. The keys of one type all start the same, so the end tells them apart.
# Only plain characters count, as in the table, so run it with LC_ALL=C.
key_awk='
    function key_parse(line,    at, sign, in_quotes) {
        gsub(/\t/, " ", line)
        gsub(/[^ -~]/, "", line)
        sub(/^ +/, "", line)
        key_options = ""
        if (line == "" || line ~ /^#/) return 0
        if (line !~ /^(ssh-|ecdsa-|sk-)/) {
            for (at = 1; at <= length(line); at++) {
                sign = substr(line, at, 1)
                if (sign == "\\" && substr(line, at + 1, 1) == "\"") at++
                else if (sign == "\"") in_quotes = !in_quotes
                else if (sign == " " && !in_quotes) break
            }
            key_options = substr(line, 1, at - 1)
            line = substr(line, at)
            sub(/^ +/, "", line)
        }
        if (line !~ /^(ssh-|ecdsa-|sk-)[^ ]+ +[^ ]/) return 0
        key_type = key_data = key_note = line
        sub(/ .*/, "", key_type)
        sub(/^[^ ]+ +/, "", key_data)
        sub(/ .*/, "", key_data)
        sub(/^[^ ]+ +[^ ]+ */, "", key_note)
        return 1
    }
    function short_key(data) { return length(data) > 33 ? substr(data, 1, 15) "..." substr(data, length(data) - 14) : data }'

# Usage: key_table ROWS. Makes the table of public SSH keys that every script shows, for key_table_show. ROWS has a line for each key: the
# source, a tab and the line as in authorized_keys. Other lines are left out, and a key that comes again too. The table goes into
# $key_table_text and the number of its rows into $key_table_count. It fits 80 columns.
# Most of it is text from someone else, so only plain characters stay. A key with options in front has a * at its type, as the comment is
# free text and could claim anything.
# With a number of columns as a second argument, the text is for key_tick and fits those. A line then has these parts, with a tab between them: a name for the key without spaces,
# the key without its comment, the row of the table and the source. The name comes from the key, so it stays the same in another table.
key_table() {
    key_table_text=$(printf '%s\n' "$1" | LC_ALL=C tr -cd '\n\t\40-\176' |
        LC_ALL=C awk -v none="$none_text" -v head="$color_bold$color_magenta" -v off="$color_off" -v ticks="${2:+1}" -v columns="${2:-80}" "$key_awk"'
        function fit(text, wide) { return length(text) > wide ? substr(text, 1, wide - 3) "..." : text }
        function put(row,    text) {
            text = sprintf("%-" type_width "s  %-" key_width "s  %-" note_width "s  %s", type[row], key[row], fit(note[row], note_width), fit(source[row], source_width))
            sub(/ +$/, "", text)
            if (ticks) print name[row] "\t" line[row] "\t" text "\t" source[row]
            else print "  " (row ? text : head text off)
        }
        function widest(cells,    row, wide) { for (row = 0; row <= count; row++) if (length(cells[row]) > wide) wide = length(cells[row]); return wide }
        BEGIN { type[0] = "Type"; key[0] = "Public key"; note[0] = "Comment"; source[0] = "Source" }
        {
            at = index($0, "\t")
            if (!at || !key_parse(substr($0, at + 1)) || seen[key_options, key_type, key_data]++) next
            source[++count] = substr($0, 1, at - 1)
            line[count] = (key_options == "" ? "" : key_options " ") key_type " " key_data
            name[count] = length(key_data) > 20 ? substr(key_data, length(key_data) - 19) : key_data
            # The same key can also be there with options. They are in the name, as the order can be another one in the next table.
            if (key_options != "") name[count] = name[count] "-" key_options
            gsub(/[^A-Za-z0-9+\/=-]/, "_", name[count])
            while (name[count] in named) name[count] = name[count] "-"
            named[name[count]] = 1
            sub(/@openssh\.com$/, "", key_type)
            sub(/-sha2-/, "-", key_type)
            type[count] = fit(key_type, 17) (key_options == "" ? "" : "*")
            if (key_options != "") starred = 1
            key[count] = short_key(key_data)
            note[count] = key_note == "" ? none : key_note
        }
        END {
            type_width = widest(type); key_width = widest(key); note_width = widest(note); source_width = widest(source)
            # 2 in front of the row, or 9 with a box, and 2 between the columns. A comment keeps 8 when the source is long.
            room = (ticks ? columns - 9 : 80 - 2) - 6 - type_width - key_width
            if (source_width + note_width > room) {
                least = note_width < 8 ? note_width : 8
                if (source_width > room - least) source_width = room - least
                note_width = room - source_width
            }
            for (row = 0; row <= count; row++) put(row)
            if (starred && !ticks) print "  * This line starts with options, such as from= or command=."
            print count + 0
        }')
    key_table_count=${key_table_text##*"$back_nl"}
    key_table_text=${key_table_text%"$back_nl"*}
}

# Usage: key_rows SOURCE KEYS. Prints KEYS, one per line, as rows for key_table.
key_rows() {
    [ -z "$2" ] || printf '%s\n' "$2" | while IFS= read -r key_row; do printf '%s\t%s\n' "$1" "$key_row"; done
}

key_table_show() {
    [ -z "$say_off" ] || return 0
    printf '%s\n' "$key_table_text"
    line_before='' file_gap=''
}

# Usage: keys_without KEYS [rows]. Prints what it reads, without the lines that have one of KEYS. Both have lines as in authorized_keys, and
# with rows it reads rows for key_table. A key with other options in front of it is another key. The comment does not count.
keys_without() {
    { printf '%s\n' "$1" | LC_ALL=C sed 's/^/-/'; LC_ALL=C sed 's/^/+/'; } | LC_ALL=C awk -v rows="${2-}" "$key_awk"'
        {
            text = substr($0, 2)
            is_key = key_parse(rows != "" && /^[+]/ ? substr(text, index(text, "\t") + 1) : text)
        }
        /^-/ { if (is_key) out[key_options, key_type, key_data] = 1; next }
        !is_key || !((key_options, key_type, key_data) in out) { print text }'
}

# Usage: key_tick TITLE ROWS OFF CHECK. Shows the keys of ROWS, as for key_table, as a list where each one can be ticked. OFF has the keys
# that start without a tick, as lines of authorized_keys. CHECK is as for tick, and can find the rows in $key_table_text. The keys without
# a tick in the end go into $key_off, as such lines.
key_tick() {
    # A wide terminal shows more of the comments. On one below 80 columns, tick wraps the cells.
    tick_look
    key_table "$2" "$((tick_width > 80 ? tick_width : 80))"
    key_table_rows=$(printf '%s\n' "$key_table_text" | tail -n +2)
    ! printf '%s\n' "$key_table_rows" | cut -f 2 | grep -Eqv '^(ssh-|ecdsa-|sk-)' ||
        log "A type with a * is of a line that starts with options, such as from= or command=."
    tick "$1" "$(printf '%s\n' "$key_table_rows" | cut -f 1,2 | keys_without "$3" rows | cut -f 1 | paste -sd ' ' -)" \
        "$(printf '%s\n' "$key_table_rows" | cut -f 3)" "$4" "$(printf '%s\n' "$key_table_text" | head -n 1 | cut -f 3)" \
        "$(printf '%s\n' "$key_table_rows" | cut -f 1)"
    [ -z "$back" ] || return 0
    key_off=$(printf '%s\n' "$key_table_rows" | awk -F '\t' -v on=" $answer " '!index(on, " " $1 " ") { print $2 }')
}

# Usage: keys_fetch ADDRESS NAME [CURL_OPTION...]. Downloads public SSH keys, for keys_show.
# NAME is shown to the user, and becomes the comment of each key. The keys go into $fetched, their number into $fetched_count, and the keys
# with the comment they came with into $fetched_notes. If it fails, $fetched stays empty and $problem says why.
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
    # Other control characters go too, as the comment of a key ends up in authorized_keys.
    LC_ALL=C tr -d '\000-\010\013-\037\177' <"$fetch_dir/answer" | LC_ALL=C sed "1s/^$(printf '\357\273\277')//" >"$fetch_dir/lines"
    if LC_ALL=C grep -Eq 'BEGIN .*PRIVATE KEY|PRIVATE KEY FILE FORMAT|^PuTTY-User-Key-File' "$fetch_dir/lines"; then
        fetch_kind=private
        problem="There is a private key in '$fetch_name'. Nothing from it was used. Others may have read that key, so stop using it, and give the address of the public key."
        return 0
    fi
    : >"$fetch_dir/keys"
    fetch_bad=0
    fetched_notes=
    while read -r type key comment || [ -n "$type" ]; do
        case $type in
            ''|'#'*) continue ;;
            ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com) ;;
            *) key= ;;
        esac
        case $key in ''|*[!A-Za-z0-9+/=]*) fetch_bad=$((fetch_bad + 1)); continue ;; esac
        fetch_note="$type $key${comment:+ $comment}"
        [ -n "${1-}" ] && [ -n "$comment" ] || comment=$fetch_name
        printf '%s %s %s\n' "$type" "$key" "$comment" >"$fetch_dir/key"
        if ! ssh-keygen -l -f "$fetch_dir/key" >/dev/null 2>&1 </dev/null; then
            fetch_bad=$((fetch_bad + 1))
        elif ! grep -Fq -e "$type $key " "$fetch_dir/keys"; then
            cat "$fetch_dir/key" >>"$fetch_dir/keys"
            fetched_notes="$fetched_notes${fetched_notes:+$back_nl}$fetch_note"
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

# Usage: ask_keys FETCH QUESTION CHECK [DEFAULT]. FETCH is github_fetch or url_fetch. Asks until the keys are read. The caller then shows
# them with key_table, or key_tick once for all sources. An empty answer adds none. With a DEFAULT, Enter takes that instead,
# but only the first time.
ask_keys() {
    keys_default=${4-}
    while :; do
        # Without a value, this forgets the keys of an answer before this one.
        "$1" ''
        back_mark=$back_done
        # The keys of one user are no default for another one.
        ask_about=${user-}
        if [ -n "$keys_default" ]; then ask "$2" "$keys_default" "$3"; else ask "$2. Leave empty for none" '' "$3"; fi
        keys_default=
        [ -n "$answer" ] || return 0
        "$1" "$answer"
        [ -n "$problem" ] || return 0
        error "$problem"
        back_done=$back_mark
    done
}

# Usage: ask_github_keys [ACCOUNT]. Asks for the GitHub account whose keys can log in. The default is ACCOUNT, or else the one that belongs
# to this machine. proxmox-container.sh can have looked that up already, for the Git import.
ask_github_keys() {
    [ -z "$back" ] || return 0
    if [ -z "${1-}" ] && [ -z "${github_found+set}" ]; then
        find_github_user
        github_found_show
    fi
    ask_keys github_fetch "GitHub name or address" check_github "${1:-$github_found}"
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
            # The comment is text from someone else, so only plain characters stay. The key is short as in key_table.
            key_text=$(LC_ALL=C tr -cd '\n\40-\176' <"$key_dir/new/pub" | awk "$key_awk"'
                NR == 1 && key_parse($0) { print key_type, short_key(key_data), substr(key_note, 1, 60) }')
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
        back_mark=$back_done
        table_rows 'Key|File|Public key' "$(printf '%s\n' "$keys_offered" | awk -F '\t' '{ print "key" NR "\t" $1 ($3 == "" ? "" : " (" $3 ")") "\t" $2 }')
file	Another file	-"
        tick "Private SSH keys to copy to '$1', one of each type" '' "$table_body" check_anything "$table_head"
        for key_choice in $answer; do
            if [ "$key_choice" = file ]; then
                ask_about=$1
                ask "Private SSH key file. Leave empty for none" '' check_private_key
            else
                answer=$(printf '%s\n' "$keys_offered" | cut -f 1 | sed -n "${key_choice#key}p")
            fi
            [ -z "$answer" ] || private_keys="$private_keys${private_keys:+
}$answer"
        done
        [ -z "$back" ] || return 0
        private_keys_check "$private_keys"
        [ -n "$problem" ] || return 0
        error "$problem"
        back_done=$back_mark
    done
}

# The loader checks this last line, so a file that was cut off is never used.
# <--Febkosq8 keys.sh - end-->
