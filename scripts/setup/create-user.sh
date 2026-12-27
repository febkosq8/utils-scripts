#!/bin/sh
# Creates a sudo user and gives it SSH keys. An existing user is kept and updated.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/create-user.sh | sudo sh -s -- [--user <userName>] [--full-name <fullName>] [--add-user-public-ssh-keys <existingUserName>] [--github-user <githubNameOrUrl>] [--add-github-user-public-ssh-keys] [--add-url-public-ssh-keys <urlToPublicKeys>] [--add-febkosq8-public-ssh-keys] [--only-public-ssh-keys <pathToPublicKeys>] [--add-private-ssh-key <pathToPrivateKey>] [--passwordless-sudo|--no-passwordless-sudo] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.11.0'
title='User setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Creates a sudo user and gives it SSH keys. An existing user is kept and updated.'
usage='create-user.sh [--user <userName>] [--full-name <fullName>] [--add-user-public-ssh-keys <existingUserName>] [--github-user <githubNameOrUrl>] [--add-github-user-public-ssh-keys] [--add-url-public-ssh-keys <urlToPublicKeys>] [--add-febkosq8-public-ssh-keys] [--only-public-ssh-keys <pathToPublicKeys>] [--add-private-ssh-key <pathToPrivateKey>] [--passwordless-sudo|--no-passwordless-sudo] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]
  --add-febkosq8-public-ssh-keys lets Febkosq8 log in as the user, with the SSH keys Febkosq8 owns.
  --only-public-ssh-keys adds only those keys of the other options that are in this file too.'

add_keys_url='https://github.com/febkosq8/utils-scripts/releases/latest/download/add-keys.sh'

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

# Usage: own_lines FILE. Puts the lines of FILE that are in no Febkosq8 block, also not in the one of add-keys.sh, into
# $work_dir/own, and adds the others to $work_dir/in_blocks, with single spaces. When a start or end line is missing or doubled, it is
# not clear which lines are your own, so it stops.
own_lines() {
    : >>"$work_dir/in_blocks"
    awk -v in_blocks="$work_dir/in_blocks" '
        /^# <--Febkosq8 .* keys - start-->$/ { name = $2 " " $3; start = 1 }
        /^# <--Febkosq8 .* keys - end-->$/ { name = $2 " " $3; end = 1 }
        /^# <-- BEGIN [0-9]+ keys from .* -->$/ { name = "add-keys.sh"; start = 1 }
        /^# <-- END keys from / { name = "add-keys.sh"; end = 1 }
        start { if (inside != "") exit bad = 1; inside = name }
        end { if (inside != name) exit bad = 1; inside = "" }
        inside == "" && !/^[[:space:]]*#/ { print }
        inside != "" { $1 = $1; print >> in_blocks }
        { start = end = 0 }
        END { exit bad || inside != "" }
    ' "$1" >"$work_dir/own" ||
        fail "The start and end lines of a Febkosq8 block in '$keys_file' do not match up. Fix them by hand first."
}

# Usage: keys_block TITLE KEYS FILE. Puts KEYS into a marked block in FILE, in place of the one from an earlier run.
# A key that one of your own lines limits, such as with from=, is left out. Only one that is in a block already, or was at the start,
# stays next to such a line, as removing it would take a login away. Run drop_doubles after the last block.
keys_block() {
    begin="# <--Febkosq8 $1 keys - start-->"
    end="# <--Febkosq8 $1 keys - end-->"
    block_keys=$2
    shift 2
    rm -f "$work_dir/block.new"
    own_lines "$1"
    # With single spaces, for the search below. Your own lines may have tabs.
    tr -s '\t ' '  ' <"$work_dir/own" >"$work_dir/own_keys"
    printf '%s\n' "$block_keys" | while read -r type key comment; do
        # A line that starts with the key has no options, so it has no limits.
        if ! grep -q "^ *$type $key" "$work_dir/own_keys" "$work_dir/in_blocks" && grep -Fq -e "$type $key" "$work_dir/own_keys"; then continue; fi
        printf '%s %s %s\n' "$type" "$key" "$comment"
    done >"$work_dir/block"
    debug "Keys for the block '$begin': '$(wc -l <"$work_dir/block" | tr -d ' ')' of '$(printf '%s\n' "$block_keys" | wc -l | tr -d ' ')'. The others are on lines of the user with options, such as from=."
    if grep -Fxq -e "$begin" "$1"; then debug "The block of an earlier run is replaced."; else debug "There is no such block of an earlier run."; fi
    [ ! -s "$work_dir/block" ] || printf '%s\n%s\n%s\n' "$begin" "$(cat "$work_dir/block")" "$end" >"$work_dir/block.new"
    awk -v begin="$begin" -v end="$end" -v block="$work_dir/block.new" '
        function add() { while ((getline line < block) > 0) print line; close(block); added = 1 }
        $0 == begin { inside = 1; if (!added) add() }
        !inside { print }
        $0 == end { inside = 0 }
        END { if (!added) add() }
    ' "$1" >"$work_dir/new"
    mv "$work_dir/new" "$1"
}

# Usage: drop_doubles FILE. Leaves each key of the Febkosq8 blocks in FILE once, and adds the ones it takes out to $work_dir/doubles.
# Your own line keeps a key first, then the block of add-keys.sh, then the web address, then GitHub. A line with options is never taken
# out, and does not count. A block without keys goes away. The start and end lines must match up, see own_lines.
drop_doubles() {
    awk -v doubles="$work_dir/doubles" '
        FNR == 1 { pass++; rank = 1 }
        /^# <-- BEGIN [0-9]+ keys from .* -->$/ { rank = 2 }
        /^# <--Febkosq8 URL keys - start-->$/ { rank = 3 }
        /^# <--Febkosq8 GitHub keys - start-->$/ { rank = 4 }
        { key = $1 ~ /^(ssh|ecdsa|sk)-/ ? $1 " " $2 : "" }
        pass == 1 {
            if (key != "" && (!(key in keeper) || rank < keeper[key])) keeper[key] = rank
            if (/^# <-- END keys from / || /^# <--Febkosq8 .* keys - end-->$/) rank = 1
            next
        }
        rank == 1 { print; next }
        /^# <-- BEGIN / || /^# <--Febkosq8 .* keys - start-->$/ { start_line = $0; lines = ""; count = 0; next }
        /^# <-- END keys from / || /^# <--Febkosq8 .* keys - end-->$/ {
            # Only the start line of add-keys.sh has the number of keys.
            sub(/^# <-- BEGIN [0-9]+/, "# <-- BEGIN " count, start_line)
            if (count) printf "%s\n%s%s\n", start_line, lines, $0
            rank = 1
            next
        }
        key != "" && (rank > keeper[key] || (key in kept)) { print key >> doubles; next }
        { if (key != "") kept[key] = 1; lines = lines $0 "\n"; count++ }
    ' "$1" "$1" >"$work_dir/new"
    mv "$work_dir/new" "$1"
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

# Usage: block_comment TITLE. Prints the comment of the first key in a block of keys_block in $work_dir/old, which says where it is from.
block_comment() {
    sed -n "/^# <--Febkosq8 $1 keys - start-->\$/,/^# <--Febkosq8 $1 keys - end-->\$/p" "$work_dir/old" | awk '!/^#/ && NF > 2 { print $3; exit }'
}

# Makes the new authorized_keys of $user in $work_dir/keys, from the file that is there and the chosen sources. Nothing changes yet, so the
# user can see every key first. That same file is then written, and no list of keys is read again in between.
keys_plan() {
    keys_now "$work_dir/old" || fail "Could not read '$keys_file' as user '$user'. It must belong to '$user'."
    for plan_file in in_blocks doubles left_out copied; do : >"$work_dir/$plan_file"; done
    debug "Lines in '$keys_file' before this: '$(wc -l <"$work_dir/old" | tr -d ' ')'. They all stay, except in a block that is replaced."
    # The lines that are there stay as they are. This also ends the last line, if it has no end.
    awk 1 "$work_dir/old" >"$work_dir/keys"
    own_lines "$work_dir/keys"
    # This comes before the other blocks, as they leave out what is in the one of add-keys.sh. It gets a copy in a home folder of its own.
    if [ "$add_febkosq8_ssh_keys" -eq 1 ]; then
        run curl -fsSL "$add_keys_url" -o "$work_dir/add-keys.sh" || fail "Could not download add-keys.sh."
        mkdir -p "$work_dir/home/.ssh"
        cat "$work_dir/keys" >"$work_dir/home/.ssh/authorized_keys"
        show_command env HOME="$work_dir/home" sh "$work_dir/add-keys.sh"
        env HOME="$work_dir/home" sh "$work_dir/add-keys.sh" >"$work_dir/add-keys.log" 2>&1 </dev/null ||
            fail "Could not add Febkosq8's SSH keys: $(tail -n 1 "$work_dir/add-keys.log" | sed 's/^.*\[add-keys\] //')"
        while IFS= read -r plan_line; do debug "add-keys.sh: ${plan_line#*"[add-keys] "}"; done <"$work_dir/add-keys.log"
        cat "$work_dir/home/.ssh/authorized_keys" >"$work_dir/keys"
        own_lines "$work_dir/keys"
    fi
    # From the other user come only keys that are not among your own yet, and no key that one of your own lines limits, such as with from=:
    # a second line would lift that limit.
    if [ -n "$copy_from" ]; then
        keys_to_copy "$copy_from" >"$work_dir/login_keys"
        no_login=$(grep -v '^[[:space:]]*#' "$(home_of "$copy_from")/.ssh/authorized_keys" | grep -E '(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' | grep -cvxF -f "$work_dir/login_keys") || :
        [ "$no_login" -eq 0 ] ||
            warn "Left out '$no_login' keys of '$copy_from' that only run a command, have an end date or are of the old type ssh-dss."
        awk -v left_out="$work_dir/left_out" -v doubles="$work_dir/doubles" '
            {
                key = ""
                for (at = 1; at < NF && key == ""; at++)
                    if ($at ~ /^(ssh|ecdsa|sk)-/ && $(at + 1) ~ /^AAAA/) key = $at " " $(at + 1)
            }
            # The loop also counts once after the key, so a key without options in front of it ends at 2.
            own { seen[$0] = 1; if (key != "" && at > 2) limited[key] = 1; if (key != "" && at == 2) plain[key] = 1; next }
            !NF || /^[[:space:]]*#/ { next }
            key in plain { print key >> doubles; next }
            seen[$0]++ { next }
            key in limited { print > left_out; next }
            { if (key != "" && at == 2) plain[key] = 1; print }
        ' own=1 "$work_dir/own" own=0 "$work_dir/login_keys" >"$work_dir/copied"
        cat "$work_dir/copied" >>"$work_dir/keys"
        left_out=$(wc -l <"$work_dir/left_out" | tr -d ' ')
        debug "Lines after adding the ones of '$copy_from' that were not there yet: '$(wc -l <"$work_dir/keys" | tr -d ' ')'."
        [ "$left_out" -eq 0 ] ||
            warn "Left out '$left_out' keys of '$copy_from', because '$user' has them on lines with options, such as from=."
    fi
    [ -z "$url" ] || keys_block URL "$url_keys" "$work_dir/keys"
    [ -z "$github" ] || keys_block GitHub "$github_keys" "$work_dir/keys"
    if [ -n "$only_keys" ]; then
        # The new keys that are not in the list of --only-public-ssh-keys.
        not_listed=$(keys_without "$only_keys$back_nl$(cat "$work_dir/old")" <"$work_dir/keys")
        keys_without "$not_listed" <"$work_dir/keys" >"$work_dir/listed"
        mv "$work_dir/listed" "$work_dir/keys"
        not_found=$(printf '%s\n' "$only_keys" | keys_without "$(cat "$work_dir/keys")" | grep -c .) || :
        [ "$not_found" -eq 0 ] || warn "Keys of --only-public-ssh-keys that no chosen source has: '$not_found'. They are not added."
    fi
    drop_doubles "$work_dir/keys"
}

# Usage: plan_rows FILE. Prints the keys of FILE, which is $work_dir/old or one made from it, as rows for key_table. The source is the block
# that a key is in. A key from the web shows the comment that it came with, as the one in the file is only its address.
plan_rows() {
    printf '%s\n' "$url_notes" >"$work_dir/url_notes"
    LC_ALL=C awk -v notes="$work_dir/url_notes" -v copied="$work_dir/copied" -v copied_from="User $copy_from" "$key_awk"'
        BEGIN {
            while ((getline line < notes) > 0) if (key_parse(line)) web_note[key_type, key_data] = key_note
            while ((getline line < copied) > 0) is_copied[line] = 1
            source = "In file"
        }
        /^# <-- BEGIN [0-9]+ keys from .* -->$/ { source = "Febkosq8" }
        /^# <--Febkosq8 URL keys - start-->$/ { source = "Web address" }
        /^# <--Febkosq8 GitHub keys - start-->$/ { source = "GitHub" }
        /^# <-- END keys from / || /^# <--Febkosq8 .* keys - end-->$/ { source = "In file" }
        !key_parse($0) { next }
        {
            row_source = source
            if (source == "In file" && ($0 in is_copied)) row_source = copied_from
            if (source == "Web address") {
                if (key_note ~ /^https:\/\//) {
                    row_source = substr(key_note, 9)
                    sub(/[\/?#].*/, "", row_source)
                }
                key_note = web_note[key_type, key_data]
            }
            if (source == "GitHub") key_note = ""
            print row_source "\t" (key_options == "" ? "" : key_options " ") key_type " " key_data " " key_note
        }' "$1"
}

# Usage: keys_same FILE. Checks if FILE has the same keys as $work_dir/old, each one as often. The order and the comments do not count.
keys_same() {
    for same_file in "$work_dir/old" "$1"; do
        LC_ALL=C awk "$key_awk"'key_parse($0) { print key_options, key_type, key_data }' "$same_file" | LC_ALL=C sort >"$same_file.sorted"
    done
    cmp -s "$work_dir/old.sorted" "$1.sorted"
}

# Lets the user tick the keys of keys_plan, and puts the result into $work_dir/keys. A key that is there now, or is from a source that is new
# in this run, starts ticked. When keys that are there now would go, it asks once more.
keys_choose() {
    plan_rows "$work_dir/keys" >"$work_dir/rows"
    plan_rows "$work_dir/old" >"$work_dir/old_rows"
    # The sources that the file had already, by their names in the table.
    rows_there=
    for there_source in $sources_there; do
        case $there_source in
            febkosq8) rows_there="$rows_there Febkosq8" ;;
            github) [ "$github" != "$github_there" ] || rows_there="$rows_there GitHub" ;;
            url) [ "$url" != "$url_there" ] || { url_host=${url#https://}; rows_there="$rows_there ${url_host%%[/?#]*}"; } ;;
        esac
    done
    # Such a key can be one that the user left out last time. $keys_seen has the keys of an earlier table in this run.
    left_rows=$(keys_without "$keys_seen$back_nl$(cat "$work_dir/old")" rows <"$work_dir/rows" |
        awk -F '\t' -v there="$rows_there " 'index(there, " " $1 " ")')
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
        keys_off=$key_off
        keys_without "$keys_off" <"$work_dir/keys" >"$work_dir/ticked"
        # A key that its source no longer has becomes a line of its own.
        keys_without "$keys_off$back_nl$(cat "$work_dir/keys")" <"$work_dir/old" | LC_ALL=C awk "$key_awk"'key_parse($0) && !seen[key_options, key_type, key_data]++' >>"$work_dir/ticked"
        drop_doubles "$work_dir/ticked"
        lost_rows=$(keys_without "$(cat "$work_dir/ticked")" rows <"$work_dir/old_rows")
        [ -n "$lost_rows" ] || break
        key_table "$lost_rows"
        log "SSH keys that '$user' has now and loses:"
        key_table_show
        [ -n "$(key_lines "$work_dir/ticked" "$keys_home/.ssh/authorized_keys2")" ] ||
            warn "No SSH key would be left that can log in as '$user', so '$user' may be locked out."
        ask_show=key_table_show
        if [ "$key_table_count" -eq 1 ]; then
            ask_yes "Remove this SSH key of '$user'? It can then no longer log in" n
        else
            ask_yes "Remove these '$key_table_count' SSH keys of '$user'? They can then no longer log in" n
        fi
        [ "$answer" -eq 0 ] || break
        log "These SSH keys have their tick again."
        keys_off=$(printf '%s\n' "$keys_off" | keys_without "$(printf '%s\n' "$lost_rows" | cut -f 2-)")
    done
    if keys_same "$work_dir/ticked"; then
        copy_from='' github='' url='' add_febkosq8_ssh_keys=0
        log "The SSH keys of '$user' stay as they are."
    else
        mv "$work_dir/ticked" "$work_dir/keys"
    fi
}

# Shows the keys of keys_plan, with a warning for those that leave the file. When the user chose a source in a question, keys_choose does that.
keys_confirm() {
    [ "$keys_asked" -eq 0 ] || { keys_choose; return 0; }
    # The end line of add-keys.sh has the time of the last run.
    if [ "$(awk '!/^# <-- END keys from /' "$work_dir/old")" = "$(awk '!/^# <-- END keys from /' "$work_dir/keys")" ]; then
        log "User '$user' has all these SSH keys already, so the list stays the same."
        return 0
    fi
    doubles=$(sort -u "$work_dir/doubles" | wc -l | tr -d ' ')
    [ "$doubles" -eq 0 ] || log "Left out '$doubles' SSH keys that are in the file already, so each key is there once."
    plan_rows "$work_dir/keys" >"$work_dir/rows"
    plan_rows "$work_dir/old" >"$work_dir/old_rows"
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

    work_dir=$(mktemp -d)
    state_hook=work_end
    # A source that is in the file already starts ticked, and its account or address is the default. Without questions nothing is added by
    # itself.
    keys_asked=0 sources_there='' github_there='' url_there='' keys_off='' keys_seen=''
    if can_ask; then
        keys_now "$work_dir/old" 2>/dev/null || debug "Could not read '$keys_file' as user '$user', so no source starts ticked."
        github_there=$(github_name "$(block_comment GitHub | sed -n 's#^github\.com/##p')")
        url_there=$(block_comment URL)
        find_problem check_url "$url_there"
        [ -z "$problem" ] || url_there=
        ! grep -q '^# <--Febkosq8 GitHub keys - start-->$' "$work_dir/old" || sources_there="$sources_there github"
        ! grep -q '^# <--Febkosq8 URL keys - start-->$' "$work_dir/old" || sources_there="$sources_there url"
        ! grep -Eq '^# <-- BEGIN [0-9]+ keys from .* -->$' "$work_dir/old" || sources_there="$sources_there febkosq8"
        debug "In the SSH keys of '$user' now: sources $(quoted "${sources_there# }"), GitHub account $(quoted "$github_there"), address $(quoted "$url_there")."
    fi

    if [ -n "$github" ]; then
        from_flag "GitHub account" --github-user "$github"
    elif [ "$add_github" -eq 1 ]; then
        keys_asked=1
        ask_github_keys "$github_there"
    fi

    # Where the user's SSH keys come from, without what an option already set.
    with_keys=$(key_users)
    debug "Users on this machine who have public SSH keys: $(quoted "$with_keys")."
    if can_ask && printf '%s\n' "$with_keys" | grep -Fxq -e "$user"; then
        log "User '$user' has SSH keys already. They stay, and what you choose is added."
    fi
    # Copying from the user itself would do nothing. With one other user, the row says who that is, as that is not asked then.
    with_keys=$(printf '%s\n' "$with_keys" | grep -vxF -e "$user" |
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
                    choose "Copy the SSH keys of" "$copy_only" "$table_body" "$table_head"
                    copy_from=$answer ;;
                github) ask_github_keys "$github_there" ;;
                url) ask_keys url_fetch "The https address of the keys. Whoever controls it decides who can log in" check_url "$url_there" ;;
                febkosq8) add_febkosq8_ssh_keys=1 ;;
            esac
        done
    fi
    if keys_chosen; then
        keys_plan
        keys_confirm
    fi
    if [ -n "$private_keys" ]; then
        from_flag "Private SSH keys to copy" --add-private-ssh-key "$(printf '%s\n' "$private_keys" | paste -sd ' ' -)"
    else
        # A new user has no folder yet, and then this path is of no key.
        ask_private_keys "$user" "$(home_of "$user")/.ssh"
    fi
    passwordless_now=0
    ! sudo_is_free "$user" || passwordless_now=1
    debug "By 'sudo -l -U $user', '$user' can use sudo for everything without a password now: '$passwordless_now'."
    # Full sudo is a new power for a user who is there and lacks it, so that takes a yes or --passwordless-sudo. In a new container of
    # ubuntu-container.sh, which sets FEBKOSQ8_STEP, the user of the template gets it too.
    give_sudo=1
    if ! id "$user" >/dev/null 2>&1; then
        debug "User '$user' is new, so it gets full sudo."
    elif sudo_is_full "$user"; then
        debug "User '$user' has full sudo already."
    elif [ "$passwordless" = 1 ] || [ "${FEBKOSQ8_STEP:-}" = 1 ]; then
        debug "User '$user' lacks full sudo now, and gets it because of $(if [ "$passwordless" = 1 ]; then echo --passwordless-sudo; else echo 'the setup of a new container'; fi)."
    else
        ask_yes "User '$user' cannot use sudo for everything now. Let '$user' run every command as root with sudo?" n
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

    debug "User: $user. Copy keys from: ${copy_from:-$none_text}. GitHub: ${github:-$none_text}. Address: ${url:-$none_text}. Febkosq8's keys: $add_febkosq8_ssh_keys. Private keys: $(printf '%s\n' "${private_keys:-$none_text}" | paste -sd ' ' -). Full sudo: $give_sudo. Passwordless sudo: $passwordless."

    mkdir "$work_dir/private"
    private_keys_read "$private_keys" "$work_dir/private"
    [ -z "$problem" ] || fail "$problem"
    for key_part in "$work_dir"/private/id_*; do
        [ ! -d "$key_part" ] || private_key_plan "$key_part"
    done

    # For a new user, the warning at the end also shows in a run of sync-machine.sh, as that does not name the user.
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
        if ! cmp -s "$work_dir/now" "$work_dir/old"; then
            warn "The SSH keys of '$user' changed in the meantime, so the list is made again."
            keys_plan
            keys_confirm
        fi
    fi
    if keys_chosen; then
        # shellcheck disable=SC2016 # The user's shell expands these.
        run runuser -u "$user" -- sh -c 'umask 077; mkdir -p "$1" && chmod 700 "$1"' sh "$user_home/.ssh" </dev/null ||
            fail "Could not set up '$user_home/.ssh' as user '$user'. It must belong to '$user'."
        # A link stays, and the file it leads to gets the keys. The user writes it, so it leads nowhere the user cannot write.
        [ ! -L "$keys_file" ] || keys_file=$(runuser -u "$user" -- readlink -f "$keys_file" </dev/null) || fail "'$keys_file' is a link that leads nowhere."
        user_write "$user" "$keys_file" 600 <"$work_dir/keys" || fail "Could not write '$keys_file' as user '$user'."
        if [ "$keys_asked" -eq 1 ]; then
            success "The SSH keys that you ticked for '$user' are in place."
        else
            [ "$add_febkosq8_ssh_keys" -eq 0 ] || success "SSH keys of Febkosq8 are in place."
            [ -z "$copy_from" ] || success "SSH keys copied from '$copy_from'."
            [ -z "$github" ] || success "SSH keys of 'github.com/$github' are in place."
            [ -z "$url" ] || success "SSH keys from '$url' are in place."
        fi
    else
        debug "No new public SSH keys were chosen, so this step does not change authorized_keys."
    fi

    for key_part in "$work_dir"/private/id_*; do
        [ ! -d "$key_part" ] || private_key_write "$key_part"
    done

    [ "$give_sudo" -eq 0 ] || give_full_sudo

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

# Writes the sudo rule of $user, and sees to a password when sudo asks for one.
give_full_sudo() {
    # The admin group has a different name on each Linux system, so give the user a rule of their own.
    sudo_tag=
    [ "$passwordless" -eq 0 ] || sudo_tag='NOPASSWD: '
    cat > "$work_dir/sudoers" <<EOF
# Written by create-user.sh from $repo
# Running it again for this user replaces this file.
$user ALL=(ALL:ALL) ${sudo_tag}ALL
EOF
    show_read visudo -cf "$work_dir/sudoers"
    visudo -cf "$work_dir/sudoers" >/dev/null || fail "The sudo rule is not valid. Nothing was changed for sudo."
    run install -m 440 -o root -g root "$work_dir/sudoers" "/etc/sudoers.d/90-$user"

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
            # passwd can stop after a typing error, so it gets three tries.
            passwd "$user" </dev/tty || passwd "$user" </dev/tty || passwd "$user" </dev/tty ||
                warn "User '$user' still has no password, so sudo will not work yet. Run: sudo passwd $user"
        else
            # The to-do list of ubuntu-container.sh has this too.
            warn_alone "User '$user' has no password, so sudo will not work yet. Run: sudo passwd $user"
        fi
    else
        debug "User '$user' has a password already, so sudo works."
    fi
}

main "$@"
