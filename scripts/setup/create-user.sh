#!/bin/sh
# Creates a sudo user and gives it SSH keys. An existing user is kept and updated.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/create-user.sh | sudo sh -s -- [--user <userName>] [--full-name <fullName>] [--add-user-public-ssh-keys <existingUserName>] [--github-user <githubNameOrUrl>] [--add-github-user-public-ssh-keys] [--add-url-public-ssh-keys <urlToPublicKeys>] [--add-febkosq8-public-ssh-keys] [--only-public-ssh-keys <pathToPublicKeys>] [--add-private-ssh-key <pathToPrivateKey>] [--passwordless-sudo|--no-passwordless-sudo] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.13.1'
title='User setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Creates a sudo user and gives it SSH keys. An existing user is kept and updated.'
usage='create-user.sh [--user <userName>] [--full-name <fullName>] [--add-user-public-ssh-keys <existingUserName>] [--github-user <githubNameOrUrl>] [--add-github-user-public-ssh-keys] [--add-url-public-ssh-keys <urlToPublicKeys>] [--add-febkosq8-public-ssh-keys] [--only-public-ssh-keys <pathToPublicKeys>] [--add-private-ssh-key <pathToPrivateKey>] [--passwordless-sudo|--no-passwordless-sudo] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]
  --add-febkosq8-public-ssh-keys lets Febkosq8 log in as the user, with the SSH keys Febkosq8 owns.
  --only-public-ssh-keys adds only those keys of the other options that are in this file too.'

# add-keys.sh reads the same address, and writes it as the source too.
febkosq8_url='https://github.com/febkosq8/utils-scripts/releases/latest/download/ssh-keys.pub'

# The name in the log lines and of the state file.
state_script='create-user'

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

# Usage: keys_to_copy USER. Prints the keys of USER that open a login, only from authorized_keys. Some systems ignore authorized_keys2, and
# an old key in it would open a login once it is copied.
keys_to_copy() {
    key_lines "$(home_of "$1")/.ssh/authorized_keys"
}

check_copy_from() {
    if ! id "$1" >/dev/null 2>&1; then
        printf "User '%s' does not exist.\n" "$1"
    elif [ -z "$(keys_to_copy "$1")" ]; then
        printf "User '%s' has no SSH key that opens a login. A key that only runs a command, has an end date or is of the old type ssh-dss does not count.\n" "$1"
    fi
}

# Usage: sudo_is_free USER. Succeeds when USER can run every command as root without a password.
sudo_is_free() {
    sudo_allows "$1" free
}

# Usage: sudo_is_full USER. The same, also when sudo asks for a password. A rule with a limit is not full: a command that is
# not allowed, NOEXEC, or an option such as NOTAFTER or CWD, except with * as the folder.
sudo_is_full() {
    sudo_allows "$1" full
}

# Usage: sudo_allows USER free|full. Asks sudo itself, so it knows any rule, also one of a group or of a cloud image. When more rules allow
# every command, the last one counts, as for sudo. Returns 1 for a new user or without sudo.
sudo_allows() {
    id "$1" >/dev/null 2>&1 && command -v sudo >/dev/null 2>&1 || return 1
    # A rule looks like "    (ALL : ALL) CWD=* NOPASSWD: /usr/bin/apt, PASSWD: ALL". A tag also counts for the commands after it.
    # A rule without such a tag does what the Defaults lines above the rules say.
    # shortcut: sudo-rs shows a Runas_Alias by its name, so such a rule does not count. Read the alias if someone uses one.
    LC_ALL=C sudo -n -l -U "$1" 2>/dev/null </dev/null | awk -v wanted="$2" '
        /^[^[:space:]]/ { in_defaults = /^Matching Defaults/ }
        in_defaults {
            count = split($0, settings, /, */)
            for (at = 1; at <= count; at++) {
                gsub(/[[:space:]]/, "", settings[at])
                if (settings[at] == "!authenticate") never_asks = 1
                if (settings[at] == "authenticate") never_asks = 0
            }
        }
        /^[[:space:]]+\(/ {
            run_as = rule = $0
            sub(/^[[:space:]]+\(/, "", run_as)
            sub(/[):].*/, "", run_as)
            if (run_as ~ /!/ || run_as !~ /(^|[ ,])(ALL|root)([ ,]|$)/) next
            sub(/^[^)]*\) */, "", rule)
            no_password = never_asks
            no_exec = has_limit = 0
            count = split(rule, commands, /, */)
            for (at = 1; at <= count; at++) {
                while (match(commands[at], /^([A-Z_]+: *|[A-Z_]+=[^ ]* +)/)) {
                    if (commands[at] ~ /^NOPASSWD:/) no_password = 1
                    if (commands[at] ~ /^PASSWD:/) no_password = 0
                    if (commands[at] ~ /^NOEXEC:/) no_exec = 1
                    if (commands[at] ~ /^EXEC:/) no_exec = 0
                    if (commands[at] ~ /^[A-Z_]+=/ && commands[at] !~ /^(CWD|CHROOT)=\* /) has_limit = 1
                    commands[at] = substr(commands[at], RLENGTH + 1)
                }
                if (commands[at] == "ALL") { free = no_password; full = !no_exec && !has_limit }
                if (commands[at] ~ /^!/) full = 0
            }
        }
        END { exit !(wanted == "full" ? full : free) }'
}

# Splits $work_dir/old. The lines that no script added go into $work_dir/above and $work_dir/below, for above and below the block of these
# scripts. The keys in the block go into $work_dir/old_block, as rows for key_rows: the source, a tab and the line. Fails when a start or
# end line is missing or doubled, as it is then not clear which lines are your own.
# It also takes the marks of older versions: a block of add-keys.sh, and one for GitHub and for an address. In the last two, the comment of
# a key is its source. A key that has no source there was put in by hand, so it counts as your own.
keys_split() {
    : >"$work_dir/above"
    : >"$work_dir/below"
    LC_ALL=C awk -v febkosq8="$febkosq8_url" -v above="$work_dir/above" -v below="$work_dir/below" "$key_awk"'
        # Your own lines keep the carriage return of Windows, if they have one.
        { start = end = ""; own_line = $0; sub(/\r$/, "") }
        /^# fus: SSH keys - start$/ { start = "fus" }
        /^# fus: SSH keys - end$/ { end = "fus" }
        /^# <-- BEGIN [0-9]+ keys from .* -->$/ { start = "add-keys" }
        /^# <-- END keys from / { end = "add-keys" }
        /^# <--Febkosq8 .* keys - start-->$/ { start = $3 }
        /^# <--Febkosq8 .* keys - end-->$/ { end = $3 }
        start != "" {
            if (inside != "") exit bad = 1
            inside = start
            placed = 1
            source = start == "add-keys" ? febkosq8 : ""
            next
        }
        end != "" {
            if (inside != end) exit bad = 1
            inside = ""
            next
        }
        inside == "" { print own_line > (placed ? below : above); next }
        inside == "fus" && /^# Source: / { source = substr($0, 11); next }
        !key_parse($0) { next }
        { text = $0 }
        inside != "fus" && inside != "add-keys" {
            source = key_note
            if (sub(/^github\.com\//, "https://github.com/", source)) source = source ".keys"
            if (source !~ /^https:\/\/[^ ]+$/) source = ""
            else if (key_options == "") text = key_type " " key_data
        }
        source == "" { print own_line > below; next }
        { print source "\t" text }
        END { exit bad || inside != "" }
    ' "$work_dir/old" >"$work_dir/old_block"
}

# Gives each key in $work_dir/new_keys that came without a comment, as all keys from GitHub do, the comment that it has in the file now.
keys_comment() {
    LC_ALL=C awk "$key_awk"'
        { text = part == "own" ? $0 : substr($0, index($0, "\t") + 1) }
        !key_parse(text) || key_options != "" { if (part == "new") print; next }
        { id = key_type " " key_data }
        part == "new" { print $0 (key_note == "" && (id in comment) ? " " comment[id] : ""); next }
        key_note != "" && !(id in comment) {
            # From the line itself, as key_note has only plain characters.
            sub(/^[ \t]*[^ \t]+[ \t]+[^ \t]+[ \t]+/, "", text)
            gsub(/[[:cntrl:]]/, "", text)
            comment[id] = text
        }
    ' part=own "$work_dir/above" "$work_dir/below" part=old "$work_dir/old_block" part=new "$work_dir/new_keys" >"$work_dir/commented"
    mv "$work_dir/commented" "$work_dir/new_keys"
}

# Moves a key from your own line into the block when a chosen source has it too, so that the source manages it from then on. With questions,
# the user ticks which ones. It takes them out of $work_dir/above and $work_dir/below, and puts them into $work_dir/adopted, as rows for
# key_table. keys_merge then adds them with the other keys of the source. A key that also has a line with options, such as from=, stays.
keys_adopt() {
    : >"$work_dir/adopted"
    # The user itself is no source for its own lines.
    adopt_rows=$(LC_ALL=C awk -v itself="User $user" "$key_awk"'
        part == "new" && index($0, itself "\t") == 1 { next }
        !key_parse(part == "own" ? $0 : substr($0, index($0, "\t") + 1)) { next }
        { id = key_type " " key_data }
        key_options != "" { limited[id] = 1; next }
        part == "own" { own[id] = 1; next }
        part == "new" && (id in own) { row[++count] = $0; key[count] = id }
        END { for (at = 1; at <= count; at++) if (!(key[at] in limited)) print row[at] }
    ' part=own "$work_dir/above" "$work_dir/below" part=old "$work_dir/old_block" part=new "$work_dir/new_keys")
    if [ -n "$only_keys" ]; then
        # Without the keys that are not in the list of --only-public-ssh-keys.
        not_listed=$(printf '%s\n' "$adopt_rows" | keys_without "$only_keys" rows | cut -f 2-)
        adopt_rows=$(printf '%s\n' "$adopt_rows" | keys_without "$not_listed" rows)
    fi
    [ -n "$adopt_rows" ] || return 0
    adopt_rows=$(printf '%s\n' "$adopt_rows" | rows_named)
    if [ "$keys_asked" -eq 1 ]; then
        log "Some SSH keys on lines of your own are also at a source that you chose. With a tick, that source manages the key: it moves into the block, and a later run can remove it when the source drops it. Without one, your line stays as it is."
        key_tick "Your own SSH keys that their source manages from now on" "$adopt_rows" "$adopt_off" check_anything
        [ -z "$back" ] || return 0
        adopt_off=$key_off
        adopt_rows=$(printf '%s\n' "$adopt_rows" | keys_without "$adopt_off" rows)
        [ -n "$adopt_rows" ] || return 0
    fi
    adopt_keys=$(printf '%s\n' "$adopt_rows" | cut -f 2-)
    key_table "$adopt_rows"
    [ "$keys_asked" -eq 1 ] ||
        log "SSH keys that move from a line of your own into the block, as a chosen source has them too: '$key_table_count'. That source manages them from now on."
    key_rows 'In file' "$adopt_keys" >"$work_dir/adopted"
    for adopt_part in above below; do
        keys_without "$adopt_keys" <"$work_dir/$adopt_part" >"$work_dir/own_left"
        mv "$work_dir/own_left" "$work_dir/$adopt_part"
    done
}

# Makes $work_dir/new_block from the keys that are in the block now and those of $work_dir/new_keys, which has the same kind of rows. A
# source in new_keys replaces its own keys, and the others stay. Each key is there once. A line of your own that keys_adopt left keeps it
# first, then Febkosq8, a web address, GitHub and another user. The keys that this leaves out go into $work_dir/doubles.
# A line with options, such as from=, always stays, and no other line of that key is added next to it, as that would lift the limit. Those keys
# go into $work_dir/left_out. Only a line that was there already stays next to it, as removing it would take a login away.
keys_merge() {
    : >"$work_dir/doubles"
    : >"$work_dir/left_out"
    LC_ALL=C awk -v febkosq8="$febkosq8_url" -v doubles="$work_dir/doubles" -v left_out="$work_dir/left_out" "$key_awk"'
        function rank(from) {
            if (from == febkosq8) return 1
            if (from ~ /^User /) return 4
            return from ~ /^https:\/\/github\.com\/[^\/]+\.keys$/ ? 3 : 2
        }
        function put(row,    line_id, is_new) {
            line_id = options[row] SUBSEP key[row]
            is_new = !(line_id in there)
            if ((line_id in keeper) || (options[row] == "" ? key[row] in own_plain : is_new && ((SUBSEP key[row]) in there))) {
                if (keeper[line_id] != name[row]) print key[row] > doubles
            } else if (is_new && (options[row] == "" ? key[row] in limited : key[row] in limited_there)) {
                print key[row] > left_out
            } else {
                keeper[line_id] = name[row]
                print source[row] "\t" text[row]
            }
        }
        part == "own" {
            if (!key_parse($0)) next
            keeper[key_options SUBSEP key_type " " key_data] = "own"
            there[key_options SUBSEP key_type " " key_data] = 1
            if (key_options == "") own_plain[key_type " " key_data] = 1
            else limited[key_type " " key_data] = limited_there[key_type " " key_data] = 1
            next
        }
        {
            tab = index($0, "\t")
            source[++count] = substr($0, 1, tab - 1)
            text[count] = substr($0, tab + 1)
            # The name of a GitHub account can be written with other capital letters.
            name[count] = rank(source[count]) == 3 ? tolower(source[count]) : source[count]
            key_parse(text[count])
            key[count] = key_type " " key_data
            options[count] = key_options
            if (key_options != "") limited[key[count]] = 1
            if (part == "old") {
                old_count = count
                there[key_options SUBSEP key[count]] = 1
                if (key_options != "") limited_there[key[count]] = 1
            } else {
                chosen[name[count]] = 1
                if (key_options != "") new_limited[key[count]] = 1
            }
        }
        END {
            for (place = 1; place <= 4; place++) for (at = 1; at <= count; at++) {
                if (rank(source[at]) != place) continue
                # The new keys of a source take the place of its first old one.
                if ((name[at] in chosen) && !placed[name[at]]++)
                    for (new_at = old_count + 1; new_at <= count; new_at++) if (name[new_at] == name[at]) put(new_at)
                # A line without options also stays when its source has the key only with options now.
                if (at <= old_count && (!(name[at] in chosen) || options[at] != "" || (key[at] in new_limited))) put(at)
            }
        }
    ' part=own "$work_dir/above" "$work_dir/below" part=old "$work_dir/old_block" part=new "$work_dir/new_keys" >"$work_dir/new_block"
}

# Usage: keys_print KEYS. Prints the new authorized_keys, from your own lines and $work_dir/new_block, but without KEYS.
keys_print() {
    keys_without "$1" <"$work_dir/above"
    print_rows=$(keys_without "$1" rows <"$work_dir/new_block")
    if [ -n "$print_rows" ]; then
        fus_start 'SSH keys'
        printf '%s\n' "$print_rows" | LC_ALL=C awk '{ tab = index($0, "\t"); print "# Source: " substr($0, 1, tab - 1); print substr($0, tab + 1) }'
        fus_end 'SSH keys'
    fi
    keys_without "$1" <"$work_dir/below"
}

# Usage: keys_order FILE. SSH uses the first line of a key that fits, such as its from=. So this stops when the lines of a key in FILE do not
# start with the options that they have in the authorized_keys of now, in the same order. A command= could then no longer limit the key. A key
# that is not in FILE at all is fine, as the user gets a warning or a question about it. With questions, a line that is not in FILE does not
# count: the user said yes to that.
keys_order() {
    order_line=$(LC_ALL=C awk -v asked="$keys_asked" "$key_awk"'
        !key_parse($0) { next }
        { id = key_type " " key_data }
        seen[part, id, key_options]++ { next }
        part == "new" { now[id] = now[id] key_options SUBSEP; next }
        !(id in now) || (asked && !(("new", id, key_options) in seen)) { next }
        !(id in line) { line[id] = FNR }
        { before[id] = before[id] key_options SUBSEP }
        END { for (id in before) if (index(now[id], before[id]) != 1) { print line[id]; exit } }
    ' part=new "$1" part=old "$work_dir/old")
    [ -z "$order_line" ] || fail "This run would change the options that count for the SSH key in line '$order_line' of '$keys_file', such as command= or from=. SSH uses the first line of a key that fits, so nothing was changed. Keep only one line with this key, by hand, and run it again."
}

# state_end calls it when the script ends, also after Ctrl-C at a question.
work_end() {
    rm -rf "$work_dir"
}

keys_chosen() {
    [ -n "$copy_from$github$url" ] || [ "$add_febkosq8_ssh_keys" -eq 1 ]
}

# Usage: keys_now FILE. Puts the authorized_keys of $user into FILE, which stays empty for a new user. The user controls that folder, so root
# reads and writes nothing in it. A planted link could lead to any file.
keys_now() {
    : >"$1"
    keys_home=$(home_of "$user")
    keys_file=$keys_home/.ssh/authorized_keys
    [ -z "$keys_home" ] || [ ! -f "$keys_file" ] || runuser -u "$user" -- cat "$keys_file" </dev/null >"$1"
}

# Usage: keys_write FILE. Makes FILE the authorized_keys of $user. A link stays, and the file it leads to gets the keys. The user writes it,
# so it leads nowhere the user cannot write.
keys_write() {
    [ ! -L "$keys_file" ] || keys_file=$(runuser -u "$user" -- readlink -f "$keys_file" </dev/null) || fail "'$keys_file' is a link that leads nowhere."
    user_write "$user" "$keys_file" 600 <"$1" || fail "Could not write '$keys_file' as user '$user'."
}

# Makes the new authorized_keys of $user in $work_dir/keys, from the file that is there and the chosen sources. Nothing changes yet, so the
# user can see every key first. That same file is then written, and no list of keys is read again in between.
keys_plan() {
    keys_now "$work_dir/old" || fail "Could not read '$keys_file' as user '$user'. It must belong to '$user'."
    keys_split || fail "The start and end lines of a block of SSH keys in '$keys_file' do not match up. Fix them by hand first."
    debug "In '$keys_file' before this: '$(wc -l <"$work_dir/old" | tr -d ' ')' lines, with '$(wc -l <"$work_dir/old_block" | tr -d ' ')' keys that these scripts added."
    if [ "$add_febkosq8_ssh_keys" -eq 1 ]; then
        problem=
        keys_fetch_once "$febkosq8_url" "$febkosq8_url" -L --max-redirs 5 --proto-redir '=https'
        [ -z "$problem" ] || fail "Could not read Febkosq8's SSH keys. $problem"
        keys_show
        febkosq8_keys=$fetched_notes
    fi
    if [ -n "$copy_from" ]; then
        copied_keys=$(keys_to_copy "$copy_from")
        printf '%s\n' "$copied_keys" >"$work_dir/login_keys"
        no_login=$(grep -v '^[[:space:]]*#' "$(home_of "$copy_from")/.ssh/authorized_keys" | grep -E '(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' | grep -cvxF -f "$work_dir/login_keys") || :
        [ "$no_login" -eq 0 ] ||
            warn "Left out '$no_login' keys of '$copy_from' that only run a command, have an end date or are of the old type ssh-dss."
    fi
    {
        [ "$add_febkosq8_ssh_keys" -eq 0 ] || key_rows "$febkosq8_url" "$febkosq8_keys"
        [ -z "$url" ] || key_rows "$url" "$url_notes"
        [ -z "$github" ] || key_rows "https://github.com/$github.keys" "$github_notes"
        [ -z "$copy_from" ] || key_rows "User $copy_from" "$copied_keys"
    } >"$work_dir/new_keys"
    keys_comment
    keys_adopt
    [ -z "$back" ] || return 0
    keys_merge
    left_out=$(sort -u "$work_dir/left_out" | wc -l | tr -d ' ')
    [ "$left_out" -eq 0 ] || warn "Left out '$left_out' SSH keys, because '$user' has them on lines with options, such as from=."
    if [ -n "$only_keys" ]; then
        # The new keys that are not in the list of --only-public-ssh-keys.
        not_listed=$(keys_without "$only_keys$back_nl$(cat "$work_dir/old")" rows <"$work_dir/new_block" | cut -f 2-)
        keys_without "$not_listed" rows <"$work_dir/new_block" >"$work_dir/listed"
        mv "$work_dir/listed" "$work_dir/new_block"
    fi
    keys_print '' >"$work_dir/keys"
    keys_order "$work_dir/keys"
    plan_rows "$work_dir/new_block" >"$work_dir/rows"
    # The keys that keys_adopt moved are in the file now too, so the user hears it when one of them would go.
    { plan_rows "$work_dir/old_block"; cat "$work_dir/adopted"; } >"$work_dir/old_rows"
    debug "Keys in the block after this: '$(wc -l <"$work_dir/new_block" | tr -d ' ')'. Keys that the chosen sources have: '$(wc -l <"$work_dir/new_keys" | tr -d ' ')'."
    [ -n "$only_keys" ] || return 0
    not_found=$(printf '%s\n' "$only_keys" | keys_without "$(cat "$work_dir/keys")" | grep -c .) || :
    [ "$not_found" -eq 0 ] || warn "Keys of --only-public-ssh-keys that no chosen source has: '$not_found'. They are not added."
}

# Usage: plan_rows BLOCK. Prints your own keys and those of BLOCK, which is $work_dir/old_block or $work_dir/new_block, as rows for
# key_table, with a short name for each source.
plan_rows() {
    {
        key_rows 'In file' "$(cat "$work_dir/above")"
        cat "$1"
        key_rows 'In file' "$(cat "$work_dir/below")"
    } | rows_named
}

# Gives each row that it reads a short name for its source, and leaves out what is not a key.
rows_named() {
    LC_ALL=C awk -v febkosq8="$febkosq8_url" "$key_awk"'
        {
            tab = index($0, "\t")
            if (!key_parse(substr($0, tab + 1))) next
            source = substr($0, 1, tab - 1)
            if (source == febkosq8) source = "Febkosq8"
            else if (source ~ /^https:\/\/github\.com\/[^\/]+\.keys$/) source = "GitHub"
            else if (sub(/^https:\/\//, "", source)) sub(/[\/?#].*/, "", source)
            print source substr($0, tab)
        }'
}

# Shows the keys that would go, from key_table.
lost_show() {
    log "SSH keys that '$user' has now and loses:"
    key_table_show
    [ -n "$(key_lines "$work_dir/ticked" "$keys_home/.ssh/authorized_keys2")" ] ||
        warn "No SSH key would be left that can log in as '$user', so '$user' may be locked out."
}

# Lets the user tick the keys of keys_plan, and puts the result into $work_dir/keys. A key that is there now, or is from a source that is new
# in this run, starts ticked. When keys that are there now would go, it asks once more.
keys_choose() {
    # New keys of a source that the file had already. Such a key can be one that the user left out last time. $keys_seen has the keys of an
    # earlier table in this run.
    left_rows=$(awk -F '\t' 'FNR == NR { there[tolower($1)] = 1; next } tolower($1) in there' "$work_dir/old_block" "$work_dir/new_block" |
        keys_without "$keys_seen$back_nl$(cat "$work_dir/old")" rows)
    key_table "$left_rows"
    [ "$key_table_count" -eq 0 ] ||
        log "SSH keys that start without a tick: '$key_table_count'. Their source was in the file already, but they were not. You left them out before, or they are new there."
    keys_off=$keys_off$back_nl$(printf '%s\n' "$left_rows" | cut -f 2-)
    gone_rows=$(keys_without "$(cat "$work_dir/keys")" rows <"$work_dir/old_rows" | sed 's/^/Gone: /')
    if [ -n "$gone_rows" ]; then
        printf '%s\n' "$gone_rows" >>"$work_dir/rows"
        key_table "$gone_rows"
        log "SSH keys that their source no longer has: '$key_table_count'. The source starts with 'Gone:'. With a tick, such a key stays."
    fi
    keys_seen=$keys_seen$back_nl$(cut -f 2- "$work_dir/rows")
    while :; do
        key_tick "SSH keys that can log in as '$user'" "$(cat "$work_dir/rows")" "$keys_off" check_anything
        [ -z "$back" ] || return 0
        keys_off=$key_off
        keys_print "$keys_off" >"$work_dir/ticked"
        # A key that its source no longer has becomes a line of its own.
        keys_without "$keys_off$back_nl$(cat "$work_dir/keys")" rows <"$work_dir/old_block" | cut -f 2- |
            LC_ALL=C awk "$key_awk"'key_parse($0) && !seen[key_options, key_type, key_data]++' >>"$work_dir/ticked"
        lost_rows=$(keys_without "$(cat "$work_dir/ticked")" rows <"$work_dir/old_rows")
        [ -n "$lost_rows" ] || break
        key_table "$lost_rows"
        lost_show
        ask_show=lost_show
        # An earlier yes only counts for the same keys.
        ask_about=$(printf '%s\n' "$lost_rows" | cut -f 2- | tr '\t\n' '  ')
        if [ "$key_table_count" -eq 1 ]; then
            ask_yes "Remove this SSH key of '$user'? It can then no longer log in" n
        else
            ask_yes "Remove these '$key_table_count' SSH keys of '$user'? They can then no longer log in" n
        fi
        [ -z "$back" ] || return 0
        [ "$answer" -eq 0 ] || break
        log "These SSH keys have their tick again."
        keys_off=$(printf '%s\n' "$keys_off" | keys_without "$(printf '%s\n' "$lost_rows" | cut -f 2-)")
    done
    keys_order "$work_dir/ticked"
    if fus_same "$work_dir/old" "$work_dir/ticked"; then
        copy_from='' github='' url='' add_febkosq8_ssh_keys=0
        log "The SSH keys of '$user' stay as they are."
    else
        mv "$work_dir/ticked" "$work_dir/keys"
    fi
}

# Shows the keys of keys_plan, with a warning for those that leave the file. When the user chose a source in a question, keys_choose does that.
keys_confirm() {
    [ "$keys_asked" -eq 0 ] || { keys_choose; return 0; }
    if fus_same "$work_dir/old" "$work_dir/keys"; then
        log "User '$user' has all these SSH keys already, so the list stays the same."
        return 0
    fi
    doubles=$(sort -u "$work_dir/doubles" | wc -l | tr -d ' ')
    [ "$doubles" -eq 0 ] || log "Left out '$doubles' SSH keys that are in the file already, so each key is there once."
    # A source that was not chosen now can still have such a key, and nothing in the file shows that.
    gone_rows=$(keys_without "$(cat "$work_dir/keys")" rows <"$work_dir/old_rows")
    if [ -n "$gone_rows" ]; then
        key_table "$gone_rows"
        warn "SSH keys that '$user' loses, as the chosen sources no longer have them: '$key_table_count'. If another source still has them, choose that one too."
        key_table_show
    fi
    key_table "$(cat "$work_dir/rows")"
    log "SSH keys that '$user' has after this:"
    key_table_show
}

# Usage: private_key_plan DIR. DIR has one key from private_keys_read. Looks at what the user has under that name, and stops
# when that is another key. For a part that is there already, it makes DIR/key_there or DIR/pub_there.
private_key_plan() {
    key_print=$(cat "$1/print")
    debug "Private SSH key '$(cat "$1/path")': name '$(cat "$1/name")', type and fingerprint $(quoted "$key_print")."
    id "$user" >/dev/null 2>&1 || { debug "User '$user' is new, so no key is in the way."; return 0; }
    key_target=$(home_of "$user")/.ssh/$(cat "$1/name")
    if [ -e "$key_target" ] || [ -L "$key_target" ]; then
        mkdir "$1/there"
        problem=$(private_key_read "$key_target" "$1/there")
        if [ -z "$problem" ]; then
            ! cmp -s "$1/key" "$1/there/key" || : >"$1/key_there"
            [ -z "$key_print" ] || [ "$(cat "$1/there/print")" != "$key_print" ] || : >"$1/key_there"
        fi
        [ -e "$1/key_there" ] || fail "'$key_target' is there already and is not the same key. Nothing was changed. Move it away first to use the new one."
        debug "'$key_target' is there already and is the same key."
    elif [ -e "$key_target.pub" ] || [ -L "$key_target.pub" ]; then
        [ -f "$key_target.pub" ] && [ -n "$key_print" ] &&
            [ "$(ssh-keygen -l -f "$key_target.pub" 2>/dev/null </dev/null | awk '{ print $NF, $2 }')" = "$key_print" ] ||
            fail "'$key_target.pub' is there already and is not known to belong to this key. Nothing was changed. Move it away first."
        : >"$1/pub_there"
        debug "'$key_target.pub' is there already and belongs to this key, so only the private part is written."
    else
        debug "There is no '$key_target' yet, so nothing is in the way."
    fi
}

# Usage: private_key_write DIR. Gives the user the key in DIR, after private_key_plan.
private_key_write() {
    key_name=$(cat "$1/name")
    key_print=$(cat "$1/print")
    key_target=$user_home/.ssh/$key_name
    if [ -e "$1/key_there" ]; then
        say RUN "chmod 600 $(command_text "$key_target"), as user '$user' and only if others can read it."
        if ! key_changed=$(key_private "$key_name"); then
            warn "Could not check or set the mode of '$key_target'. ssh refuses a key that others can read."
        elif [ -n "$key_changed" ]; then
            success "The private SSH key is already in '$key_target'. Others could read it, so its mode is now 0600."
        else
            log "The private SSH key is already in '$key_target'. Nothing changed there."
        fi
        return 0
    fi
    user_file "$key_name" 600 <"$1/key" || fail "Could not write '$key_target'."
    if [ -e "$1/pub_there" ]; then
        :
    elif [ -s "$1/pub" ]; then
        user_file "$key_name.pub" 644 <"$1/pub" || fail "Could not write '$key_target.pub'."
    else
        log "The key has a passphrase and no matching .pub file next to it, so its public part was left out."
    fi
    success "Private SSH key copied to '$key_target'.${key_print:+ Fingerprint: ${key_print#* }.}"
}

# Usage: user_file NAME MODE. Writes what it reads to a new file in the user's ~/.ssh. It runs as the user, so a link there
# leads nowhere the user cannot write. The umask keeps the file private from the start, and set -C never overwrites one.
user_file() {
    show_write "$user_home/.ssh/$1" "$user"
    # shellcheck disable=SC2016 # The user's shell expands these.
    runuser -u "$user" -- env HOME="$user_home" sh -c 'umask 077
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh" && cd "$HOME/.ssh" && (set -C && : >"$1") || exit 1
cat >"$1" && chmod "$2" "$1" || { rm -f "$1"; exit 1; }' sh "$1" "$2"
}

# Usage: key_private NAME. Makes a key in the user's ~/.ssh private when others can read it, and then prints "changed".
# It runs as the user, and leaves a link alone.
key_private() {
    # shellcheck disable=SC2016 # The user's shell expands these.
    runuser -u "$user" -- env HOME="$user_home" sh -c 'cd "$HOME/.ssh" || exit 1
[ ! -L "$1" ] || exit 0
case $(ls -ld "$1") in -???------*) ;; *) chmod 600 "$1" && echo changed ;; esac' sh "$1" </dev/null
}

# Asks for all that no option gave, and plans the new authorized_keys in $work_dir. The user is not changed yet.
questions() {
    if [ -z "$user" ]; then
        there=$(login_users)
        ! can_ask || log "Login users on this machine: $(printf '%s\n' "${there:-$none_text}" | paste -sd ' ' -)"
        if [ -n "${SUDO_USER:-}" ] && printf '%s\n' "$there" | grep -Fxq -e "$SUDO_USER"; then
            default_user=$SUDO_USER
            debug "Default user: '$default_user', who called sudo."
        elif [ "$(printf '%s\n' "$there" | wc -l)" -eq 1 ]; then
            default_user=$there
            debug "Default user: $(quoted "$default_user"), the only login user."
        else
            default_user=
            debug "There is no default user, as nobody called sudo and there is more than one login user."
        fi
        ask "User to create or update" "$default_user" check_new_user
        user=$answer
        can_ask || log "User to update: '$user'."
    else
        from_flag "User to create or update" --user "$user"
    fi

    # A source that is in the file already starts ticked, and its account or address is the default. Without questions nothing is added by
    # itself.
    keys_asked=0 sources_there='' github_there='' url_there='' keys_off='' keys_seen='' adopt_off=''
    if can_ask; then
        keys_now "$work_dir/old" 2>/dev/null || debug "Could not read '$keys_file' as user '$user', so no source starts ticked."
        keys_split || { : >"$work_dir/old_block"; debug "The start and end lines in '$keys_file' do not match up, so no source starts ticked."; }
        cut -f 1 "$work_dir/old_block" | awk '/^https:/ && !seen[$0]++' >"$work_dir/sources"
        while IFS= read -r there_source; do
            there_name=$(printf '%s\n' "$there_source" | sed -n 's#^https://github\.com/\([^/]*\)\.keys$#\1#p')
            if [ "$there_source" = "$febkosq8_url" ]; then
                sources_there="$sources_there febkosq8"
            elif [ -n "$there_name" ]; then
                github_there=${github_there:-$(github_name "$there_name")}
            elif [ -z "$url_there" ]; then
                find_problem check_url "$there_source"
                [ -n "$problem" ] || url_there=$there_source
            fi
        done <"$work_dir/sources"
        [ -z "$github_there" ] || sources_there="$sources_there github"
        [ -z "$url_there" ] || sources_there="$sources_there url"
        debug "In the SSH keys of '$user' now: sources $(quoted "${sources_there# }"), GitHub account $(quoted "$github_there"), address $(quoted "$url_there")."
    fi

    if [ -n "$github" ]; then
        from_flag "GitHub account" --github-user "$github"
    elif [ "$add_github" -eq 1 ]; then
        keys_asked=1
        ask_github_keys "$github_there"
        [ -z "$back" ] || return 0
    fi

    # Where the user's SSH keys come from, without what an option already set.
    if can_ask && printf '%s\n' "$users_with_keys" | grep -Fxq -e "$user"; then
        log "User '$user' has SSH keys already. They stay, and what you choose is added."
    fi
    # Copying from the user itself would do nothing. With one other user, the row says who that is, as that is not asked then.
    with_keys=$(printf '%s\n' "$users_with_keys" | grep -vxF -e "$user" |
        while read -r name; do [ -z "$(keys_to_copy "$name")" ] || printf '%s\n' "$name"; done) || :
    copy_only=$(only_one "$with_keys")
    sources=
    tab=$(printf '\t')
    if [ -n "$copy_from" ]; then
        from_flag "Copy the SSH keys of" --add-user-public-ssh-keys "$copy_from"
    elif [ -n "$with_keys" ]; then
        sources="user${tab}Lets in whoever logs in as $(if [ -n "$copy_only" ]; then echo "'$copy_only'"; else echo 'another user of this system'; fi)
"
    fi
    if [ "$add_github" -eq 1 ]; then
        from_flag "Add the SSH keys of the GitHub account" --add-github-user-public-ssh-keys yes
    else
        sources="${sources}github${tab}All keys of a GitHub profile. Handy if it is yours
"
    fi
    if [ -n "$url" ]; then
        from_flag "SSH keys from a web page" --add-url-public-ssh-keys "$url"
    else
        sources="${sources}url${tab}Keys from a web page. Its owner decides who gets in
"
    fi
    if [ -n "$add_febkosq8_ssh_keys" ]; then
        from_flag "Let Febkosq8 log in" --add-febkosq8-public-ssh-keys yes
    else
        sources="${sources}febkosq8${tab}Lets Febkosq8 log in. Only for Febkosq8's own servers
"
    fi
    add_febkosq8_ssh_keys=${add_febkosq8_ssh_keys:-0}
    if [ -n "$sources" ]; then
        table_rows 'Source|What it adds' "${sources%?}"
        tick "Public SSH keys that can log in as '$user'" "${sources_there# }" "$table_body" check_anything "$table_head"
        [ -z "$answer" ] || keys_asked=1
        for source in $answer; do
            case $source in
                user)
                    table_rows 'User|ID|Home' "$(printf '%s\n' "$with_keys" | user_rows)"
                    ask_about=$user
                    choose "Copy the SSH keys of" "$copy_only" "$table_body" "$table_head"
                    copy_from=$answer ;;
                github) ask_github_keys "$github_there" ;;
                url) ask_keys url_fetch "The https address of the keys. Whoever controls it decides who can log in" check_url "$url_there" ;;
                febkosq8) add_febkosq8_ssh_keys=1 ;;
            esac
            [ -z "$back" ] || return 0
        done
        [ -z "$back" ] || return 0
    fi
    if keys_chosen; then
        keys_plan
        [ -z "$back" ] || return 0
        keys_confirm
        [ -z "$back" ] || return 0
    fi
    if [ -n "$private_keys" ]; then
        from_flag "Private SSH keys to copy" --add-private-ssh-key "$(printf '%s\n' "$private_keys" | paste -sd ' ' -)"
    else
        # A new user has no folder yet, and then this path is of no key.
        ask_private_keys "$user" "$(home_of "$user")/.ssh"
        [ -z "$back" ] || return 0
    fi
    passwordless_now=0
    ! sudo_is_free "$user" || passwordless_now=1
    debug "By 'sudo -l -U $user', '$user' can use sudo for everything without a password now: '$passwordless_now'."
    # Full sudo is a new power for a user who is there and lacks it, so that takes a yes or --passwordless-sudo. In a new container of
    # proxmox-container.sh, which sets FEBKOSQ8_STEP, the user of the template gets it too.
    give_sudo=1
    if ! id "$user" >/dev/null 2>&1; then
        debug "User '$user' is new, so it gets full sudo."
    elif sudo_is_full "$user"; then
        debug "User '$user' has full sudo already."
    elif [ "$passwordless" = 1 ] || [ "${FEBKOSQ8_STEP:-}" = 1 ]; then
        debug "User '$user' lacks full sudo now, and gets it because of $(if [ "$passwordless" = 1 ]; then echo --passwordless-sudo; else echo 'the setup of a new container'; fi)."
    else
        ask_yes "User '$user' cannot use sudo for everything now. Let '$user' run every command as root with sudo?" n
        [ -z "$back" ] || return 0
        give_sudo=$answer
        [ "$give_sudo" -eq 1 ] || log "What '$user' can do with sudo stays as it is."
    fi
    if [ "$give_sudo" -eq 0 ]; then
        passwordless=$passwordless_now
    elif [ "$passwordless" = 1 ]; then
        from_flag "Sudo without a password" --passwordless-sudo yes
    elif [ "$passwordless" = 0 ]; then
        from_flag "Sudo without a password" --no-passwordless-sudo no
    elif [ "$passwordless_now" -eq 0 ]; then
        ask_yes "Let '$user' use sudo without a password?" n
        passwordless=$answer
    else
        # A user without a password could not use sudo any more, so only a clear no takes the rule away.
        if can_ask; then
            log "User '$user' can use sudo without a password now. With no, sudo asks for it again."
        else
            log "User '$user' can use sudo without a password now, and that stays. The option --no-passwordless-sudo takes it away."
        fi
        ask_yes "Let '$user' use sudo without a password?" y
        passwordless=$answer
    fi
}

main() {
    load_shared common.sh questions.sh keys.sh
    start_masked "$@"
    defaults=0
    user=
    full_name=
    copy_from=
    github_from=
    add_github=0
    github=
    github_keys=
    url_from=
    url=
    url_keys=
    url_notes=
    add_febkosq8_ssh_keys=
    only_file=
    only_keys=
    private_keys=
    passwordless=
    while [ $# -gt 0 ]; do
        case $1 in
            --user) [ $# -ge 2 ] || fail "--user needs a value."; user=$2; shift 2 ;;
            --full-name) [ -n "${2-}" ] || fail "--full-name needs a value."; full_name=$2; shift 2 ;;
            --add-user-public-ssh-keys) [ $# -ge 2 ] || fail "--add-user-public-ssh-keys needs a value."; copy_from=$2; shift 2 ;;
            --github-user) [ $# -ge 2 ] || fail "--github-user needs a value."; github_from=$2; shift 2 ;;
            --add-github-user-public-ssh-keys) add_github=1; shift ;;
            --add-url-public-ssh-keys) [ $# -ge 2 ] || fail "--add-url-public-ssh-keys needs a value."; url_from=$2; shift 2 ;;
            --add-febkosq8-public-ssh-keys) add_febkosq8_ssh_keys=1; shift ;;
            --only-public-ssh-keys) [ -n "${2-}" ] || fail "--only-public-ssh-keys needs a value."; only_file=$2; shift 2 ;;
            --add-private-ssh-key) [ $# -ge 2 ] || fail "--add-private-ssh-key needs a value."; private_keys="$private_keys${private_keys:+
}$2"; shift 2 ;;
            --add-private-ssh-key=*) fail "Put a space, not =, between --add-private-ssh-key and the file." ;;
            --passwordless-sudo|--no-passwordless-sudo)
                case $1 in --no-*) sudo_choice=0 ;; *) sudo_choice=1 ;; esac
                [ "${passwordless:-$sudo_choice}" = "$sudo_choice" ] ||
                    fail "--passwordless-sudo and --no-passwordless-sudo cannot be used together. Choose one."
                passwordless=$sudo_choice; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *)
                # The unknown option can then be a line of the key.
                [ "$mask_on" -eq 0 ] || fail "The value of --add-private-ssh-key is not a file."
                fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    if [ "$machine_ok" -eq 1 ]; then
        for tool in useradd visudo runuser; do
            machine_check "is '$tool' there"
            if command -v "$tool" >/dev/null 2>&1; then machine_passed "'$tool' is there."; else machine_failed "'$tool' is missing. Run base-system.sh first."; fi
        done
    fi
    machine_end

    check_given check_new_user "$user"
    check_given check_full_name "$full_name"
    check_given check_copy_from "$copy_from"
    private_keys_check "$private_keys"
    [ -z "$problem" ] || fail "$problem"
    if [ -n "$only_file" ]; then
        public_keys_read_file "$only_file"
        [ -z "$problem" ] || fail "$problem"
        only_keys=$fetched
    fi
    check_given check_github "$github_from"
    if [ "$add_github" -eq 0 ]; then
        [ -z "$github_from" ] || fail "--github-user needs --add-github-user-public-ssh-keys here. Without it, it does nothing."
    elif [ -z "$github_from" ] && ! can_ask; then
        fail "--add-github-user-public-ssh-keys needs an account. The option is --github-user <githubNameOrUrl>."
    fi
    if [ -n "$github_from" ]; then
        github_fetch "$github_from"
        [ -z "$problem" ] || fail "$problem"
    fi
    [ -z "$only_file" ] || can_ask || [ -n "$copy_from$github$url_from$add_febkosq8_ssh_keys" ] ||
        fail "--only-public-ssh-keys needs an option that adds public SSH keys, such as --add-user-public-ssh-keys. Without one, it does nothing."
    if [ -n "$url_from" ]; then
        url_fetch "$url_from"
        [ -z "$problem" ] || fail "$problem"
    fi

    work_dir=$(mktemp -d)
    state_hook=work_end
    users_with_keys=$(key_users)
    debug "Users on this machine who have public SSH keys: $(quoted "$users_with_keys")."
    back_run questions 'user copy_from github github_keys github_notes url url_keys url_notes add_febkosq8_ssh_keys private_keys passwordless'

    debug "User:$user. Copy keys from: ${copy_from:-$none_text}. GitHub: ${github:-$none_text}. Address: ${url:-$none_text}. Febkosq8's keys: $add_febkosq8_ssh_keys. Private keys: $(printf '%s\n' "${private_keys:-$none_text}" | paste -sd ' ' -). Full sudo: $give_sudo. Passwordless sudo: $passwordless."

    mkdir "$work_dir/private"
    private_keys_read "$private_keys" "$work_dir/private"
    [ -z "$problem" ] || fail "$problem"
    for key_part in "$work_dir"/private/id_*; do
        [ ! -d "$key_part" ] || private_key_plan "$key_part"
    done

    # For a new user, the warning at the end also shows in a run of setup-machine.sh, as that does not name the user.
    warn_login=warn_alone
    if id "$user" >/dev/null 2>&1; then
        warn_login=warn_session
        log "User '$user' already exists."
        debug "ID, home folder and shell of '$user' stay: '$(getent passwd "$user" | cut -d: -f3,6,7)'."
    else
        run useradd --create-home --shell /bin/bash "$user"
        success "User '$user' created."
    fi

    if [ -n "$full_name" ]; then
        account_text=$(getent passwd "$user" | cut -d: -f5)
        if [ "${account_text%%,*}" = "$full_name" ]; then
            log "The full name of user '$user' is '$full_name' already."
        else
            # Behind the name, after commas, can be a room and phone numbers. They stay.
            case $account_text in *,*) account_rest=,${account_text#*,} ;; *) account_rest= ;; esac
            run usermod -c "$full_name$account_rest" "$user"
            success "The full name of user '$user' is now '$full_name'."
        fi
    else
        debug "No --full-name was given, so the full name of '$user' stays as it is."
    fi

    # Lets the user read system logs, which the login summary needs: the journal, and on Debian and Ubuntu the files in /var/log.
    for group in systemd-journal adm; do
        if getent group "$group" >/dev/null; then run usermod -aG "$group" "$user"; else debug "This system has no group '$group', so it is skipped."; fi
    done

    user_home=$(home_of "$user")

    # The other questions and the new user came after the plan. So the file can be another one by now, and then the user sees the keys again.
    if keys_chosen; then
        keys_now "$work_dir/now" || fail "Could not read '$keys_file' as user '$user'. It must belong to '$user'."
        if ! fus_same "$work_dir/now" "$work_dir/old"; then
            warn "The SSH keys of '$user' changed in the meantime, so the list is made again."
            keys_plan
            keys_confirm
        fi
    fi
    if keys_chosen; then
        # shellcheck disable=SC2016 # The user's shell expands these.
        run runuser -u "$user" -- sh -c 'umask 077; mkdir -p "$1" && chmod 700 "$1"' sh "$user_home/.ssh" </dev/null ||
            fail "Could not set up '$user_home/.ssh' as user '$user'. It must belong to '$user'."
        keys_write "$work_dir/keys"
        if [ "$keys_asked" -eq 1 ]; then
            success "The SSH keys that you ticked for '$user' are in place."
        else
            [ "$add_febkosq8_ssh_keys" -eq 0 ] || success "SSH keys of Febkosq8 are in place."
            [ -z "$copy_from" ] || success "SSH keys copied from '$copy_from'."
            [ -z "$github" ] || success "SSH keys of 'github.com/$github' are in place."
            [ -z "$url" ] || success "SSH keys from '$url' are in place."
        fi
    else
        debug "No new public SSH keys were chosen, so only the time of the last sync changes in authorized_keys."
        if keys_now "$work_dir/now"; then
            fus_stamp <"$work_dir/now" >"$work_dir/keys"
            cmp -s "$work_dir/now" "$work_dir/keys" || keys_write "$work_dir/keys"
        fi
    fi

    for key_part in "$work_dir"/private/id_*; do
        [ ! -d "$key_part" ] || private_key_write "$key_part"
    done

    sudo_file=/etc/sudoers.d/90-$user
    if [ "$give_sudo" -eq 1 ]; then
        give_full_sudo
    elif [ -f "$sudo_file" ]; then
        fus_stamp <"$sudo_file" >"$work_dir/sudoers"
        cmp -s "$sudo_file" "$work_dir/sudoers" || sudo_write
    fi

    if [ -z "$(login_key_lines "$user")" ]; then
        warn "User '$user' has no SSH key that opens a login yet. Add one before you run harden-ssh.sh."
    fi
    # harden-ssh.sh names every user who may log in.
    allowed=$(sed -n 's/^AllowUsers//p' /etc/ssh/sshd_config.d/00-harden-ssh.conf 2>/dev/null) || :
    debug "Users that harden-ssh.sh lets log in: $(quoted "${allowed# }"). With $none_text, it sets no limit."
    case "$allowed " in
        ' '|*" $user "*) ;;
        *) warn "SSH does not let '$user' log in yet. Run harden-ssh.sh again, and choose '$user' too." ;;
    esac
    "$warn_login" "Log in as '$user' from a new terminal before you remove any other user."
}

# Puts $work_dir/sudoers in place, after a check.
sudo_write() {
    show_read visudo -cf "$work_dir/sudoers"
    visudo -cf "$work_dir/sudoers" >/dev/null || fail "The sudo rule is not valid. Nothing was changed for sudo."
    run install -m 440 -o root -g root "$work_dir/sudoers" "$sudo_file"
}

# Writes the sudo rule of $user, and sees to a password when sudo asks for one.
give_full_sudo() {
    # The admin group has a different name on each Linux system, so give the user a rule of their own.
    sudo_tag=
    [ "$passwordless" -eq 0 ] || sudo_tag='NOPASSWD: '
    cat > "$work_dir/sudoers" <<EOF
$(fus_header "sudo rule for $user")
$user ALL=(ALL:ALL) ${sudo_tag}ALL
EOF
    sudo_write

    # Sudo reads the files by name, and the last rule wins. So one in 90-cloud-init-users wins from 90-admin, but not from 90-ubuntu.
    if [ "$passwordless" -eq 1 ] && sudo_is_free "$user"; then
        success "User '$user' can use sudo without a password."
    elif [ "$passwordless" -eq 1 ]; then
        passwordless=0
        warn "Sudo still asks '$user' for a password, as another rule comes after the one in '/etc/sudoers.d/90-$user'. This script does not change that rule. To see all rules, run: sudo -l -U $user"
    elif sudo_is_free "$user"; then
        passwordless=1
        warn "User '$user' can still use sudo without a password, as another rule or a Defaults line wins from the rule in '/etc/sudoers.d/90-$user'. This script does not change those. To see them, run: sudo -l -U $user"
    elif [ "$passwordless_now" -eq 1 ]; then
        success "Sudo asks '$user' for a password again."
    fi
    if [ "$passwordless" -eq 1 ]; then
        :
    elif passwd -S "$user" | awk '{ exit $2 ~ /^PS?$/ }'; then
        # sudo asks for a password, and this user does not have one yet.
        if can_ask; then
            warn "Choose a password for '$user'. It is needed for sudo."
            show_command passwd "$user"
            state_flush
            take_terminal || :
            # passwd can stop after a typing error, so it gets three tries.
            passwd "$user" </dev/tty || passwd "$user" </dev/tty || passwd "$user" </dev/tty ||
                warn "User '$user' still has no password, so sudo will not work yet. Run: sudo passwd $user"
        else
            # The to-do list of proxmox-container.sh has this too.
            warn_alone "User '$user' has no password, so sudo will not work yet. Run: sudo passwd $user"
        fi
    else
        debug "User '$user' has a password already, so sudo works."
    fi
}

main "$@"
