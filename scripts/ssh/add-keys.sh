#!/bin/sh
# Adds this repository's SSH keys to a marked block in ~/.ssh/authorized_keys without duplicates.
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/add-keys.sh | sh -s --
# create-user.sh writes the same block. A change to its format goes in create-user.sh, add-keys.sh and add-keys.ps1 at once.
set -eu

version='1.0.1'

# Prints the time in UTC, such as 25-Dec-2026 17:05:04 UTC.
utc_time() {
    LC_ALL=C date -u '+%d-%b-%Y %H:%M:%S UTC'
}

log() {
    printf '[%s] [INFO] [add-keys] %s\n' "$(utc_time)" "$*"
}

log_error() {
    printf '[%s] [ERROR] [add-keys] %s\n' "$(utc_time)" "$*" >&2
}

umask 077
key_file=
new_file=
report_file=
output_file=
backup_file=
cleanup() {
    [ -z "$key_file" ] || rm -f "$key_file"
    [ -z "$new_file" ] || rm -f "$new_file"
    [ -z "$report_file" ] || rm -f "$report_file"
    [ -z "$output_file" ] || rm -f "$output_file"
    [ -z "$backup_file" ] || rm -f "$backup_file"
}
trap cleanup 0
# Without these, dash skips the cleanup when a signal ends the script, such as Ctrl-C.
trap_signals() {
    trap 'exit 129' 1
    trap 'exit 130' 2
    trap 'exit 131' 3
    trap 'exit 143' 15
}
trap_signals
key_file=$(mktemp)
new_file=$(mktemp)
report_file=$(mktemp)
keys_url='https://github.com/febkosq8/utils-scripts/releases/latest/download/ssh-keys.pub'

log "Downloading public keys from GitHub."
if ! curl -fsSL "$keys_url" -o "$key_file"; then
    log_error "Could not download public keys."
    exit 1
fi
if ! grep -Eq '^(ssh-|ecdsa-|sk-)[^ ]+ +[^ ]' "$key_file"; then
    log_error "The downloaded public-key file has no public keys."
    exit 1
fi
log "Public keys downloaded."

ssh_dir="${HOME}/.ssh"
authorized_keys="${ssh_dir}/authorized_keys"

# Prints the number of the user who owns a file. For a link that is the owner of the link itself.
owner_of() {
    ls -ldn "$1" | awk '{ print $3; exit }'
}

# When authorized_keys is a link, as for root on Proxmox, the file it leads to gets the keys and the link stays.
real_file=$authorized_keys
linked=
if [ -L "$authorized_keys" ]; then
    linked=1
    if [ ! -e "$authorized_keys" ]; then
        log_error "'$authorized_keys' is a link that leads nowhere. Nothing is changed. Fix or remove the link first."
        exit 1
    fi
    if [ ! -f "$authorized_keys" ] || ! real_file=$(readlink -f "$authorized_keys") || [ -z "$real_file" ]; then
        log_error "'$authorized_keys' is a link that does not lead to a file. Nothing is changed. Fix or remove the link first."
        exit 1
    fi
    # Someone else could have made the link to have this user, such as root, write to a file of their choice.
    me=$(owner_of "$key_file")
    for i in "$ssh_dir/." "$authorized_keys" "$real_file"; do
        if [ "$(owner_of "$i")" != "$me" ]; then
            log_error "'$authorized_keys' is a link to '$real_file', and '$i' belongs to another user. Nothing is changed."
            exit 1
        fi
    done
    log "'$authorized_keys' is a link to '$real_file'. The link stays, and that file gets the keys."
fi

# Makes the new file in new_file, with one block for all keys that these scripts added. In it, only the keys of this repository change, and
# one that it no longer has stays. A key of this repository on a line of your own moves into the block. Your other lines stay as they are,
# outside of it. Each key is there once: your own line keeps it first, then this repository, a web address, GitHub and another user.
# A line with options, such as from=, always stays, and no line without options is added next to it, as that would lift the limit. Only a
# line that was there already stays next to it, as removing it would take a login away.
# It also takes the marks of older versions. There, the comment of a key from GitHub or an address is its source. A key without a source
# was put in by hand, so it counts as your own.
# It fails when a start or end line is missing or doubled, as it is then not clear which lines are your own.
old_file=$authorized_keys
[ -f "$old_file" ] || old_file=/dev/null
awk_code=0
LC_ALL=C awk -v repository="$keys_url" -v report="$report_file" -v now="$(utc_time)" -v version="$version" '
    # Returns 1 when the line has a key, and sets key, note, has_options and options.
    function parse(line,    words) {
        gsub(/\r/, "", line)
        sub(/^[ \t]+/, "", line)
        note = options = line
        gsub(/\\"/, "", line)
        gsub(/"[^"]*"/, "", line)
        if (line ~ /^[ \t]*(#|$)/) return 0
        split(line, words)
        has_options = words[1] !~ /^(ssh-|ecdsa-|sk-)/
        if (words[1 + has_options] !~ /^(ssh-|ecdsa-|sk-)/ || words[2 + has_options] == "") return 0
        key = words[1 + has_options] " " words[2 + has_options]
        match(options, /^([^ \t"]|"(\\"|[^"])*")+/)
        options = has_options ? substr(options, 1, RLENGTH) : ""
        note = substr(note, index(note, words[2 + has_options]) + length(words[2 + has_options]))
        gsub(/^[ \t]+|[ \t]+$/, "", note)
        return 1
    }
    function add_own(line) {
        if (parse(line)) { if (has_options) limited[key] = kept_line[line] = 1; else own[key] = 1 }
        if (placed) below = below line "\n"
        else above = above line "\n"
    }
    # Your own lines, without those of the keys that move into the block.
    function without_adopted(text,    own_lines, own_count, at, kept) {
        own_count = split(text, own_lines, "\n")
        for (at = 1; at < own_count; at++)
            if (!parse(own_lines[at]) || has_options || !(key in adopted)) kept = kept own_lines[at] "\n"
        return kept
    }
    function rank(from) {
        if (from == repository) return 1
        if (from ~ /^User /) return 4
        return from ~ /^https:\/\/github\.com\/[^\/]+\.keys$/ ? 3 : 2
    }
    function put(from, line) { block = block "# Source: " from "\n" line "\n" }
    # The first file has the keys of this repository.
    NR == FNR {
        if (parse($0) && !has_options && !(key in listed)) {
            listed[key] = 1
            wanted[++wanted_count] = key
            wanted_note[wanted_count] = note
        }
        next
    }
    parse($0) && !seen["old", key, options]++ {
        if (!(key in first_line)) first_line[key] = FNR
        before[key] = before[key] options SUBSEP
    }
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
        source = start == "add-keys" ? repository : ""
        next
    }
    end != "" {
        if (inside != end) exit bad = 1
        inside = ""
        next
    }
    inside == "" { add_own(own_line); next }
    inside == "fus" && /^# Source: / { source = substr($0, 11); next }
    !parse($0) { next }
    { text = $0 }
    inside != "fus" && inside != "add-keys" {
        source = note
        if (sub(/^github\.com\//, "https://github.com/", source)) source = source ".keys"
        if (source !~ /^https:\/\/[^ ]+$/) source = ""
        else if (!has_options) text = key
    }
    source == "" { add_own(own_line); next }
    {
        row_source[++count] = source
        row_text[count] = text
        row_key[count] = key
        row_limited[count] = has_options
        if (has_options) limited[key] = 1
        else there[key] = 1
    }
    END {
        if (bad || inside != "") exit 1
        for (at = 1; at <= wanted_count; at++) {
            key = wanted[at]
            is_there = (key in own) || (key in limited) || (key in there)
            added += !is_there
            is_adopted = (key in own) && !(key in limited)
            if (is_adopted) {
                adopted[key] = 1
                moved++
                delete own[key]
            }
            print "Key #" at ": " key > report
            print "Status #" at ": " (is_adopted ? "moved from your own line into the block" : is_there ? "already present" : "added") > report
            if ((key in own) || ((key in limited) && !(key in there))) continue
            put(repository, key (wanted_note[at] == "" ? "" : " " wanted_note[at]))
            done[key] = 1
        }
        printf "Finished: keys added: %d, moved into the block: %d, already there: %d.\n", added, moved, wanted_count - added - moved > report
        above = without_adopted(above)
        below = without_adopted(below)
        for (place = 1; place <= 4; place++) for (at = 1; at <= count; at++) {
            if (rank(row_source[at]) != place) continue
            if (!row_limited[at] && ((row_key[at] in own) || (row_key[at] in done))) continue
            if (row_limited[at] ? kept_line[row_text[at]]++ : done[row_key[at]]++) continue
            put(row_source[at], row_text[at])
        }
        # SSH uses the first line of a key that fits, such as its from=. So the options of its lines must stay in the same order, and a new
        # line comes after them.
        lines_count = split(above block below, lines, "\n")
        for (at = 1; at <= lines_count; at++)
            if (parse(lines[at]) && !seen["new", key, options]++) after[key] = after[key] options SUBSEP
        for (key in before) {
            if (index(after[key], before[key]) == 1) continue
            print first_line[key] > report
            exit 3
        }
        printf "%s", above
        if (block != "") {
            print "# fus: SSH keys - start"
            print "# Managed by fus: https://github.com/febkosq8/utils-scripts @ v" version
            print "# Manual changes between the start and end line will be lost at the next sync run."
            print "# Last sync: " now
            printf "%s", block
            print "# fus: SSH keys - end"
        }
        printf "%s", below
    }
' "$key_file" "$old_file" >"$new_file" || awk_code=$?
if [ "$awk_code" -eq 3 ]; then
    log_error "This run would change the options that count for the SSH key in line '$(tail -n 1 "$report_file")' of '$authorized_keys', such as command= or from=. SSH uses the first line of a key that fits, so nothing was changed. Keep only one line with this key, by hand, and run it again."
    exit 1
elif [ "$awk_code" -ne 0 ]; then
    log_error "The start and end lines of a block of SSH keys in '$authorized_keys' do not match up. Fix them by hand first."
    exit 1
fi

log "Updating '$authorized_keys'."
mkdir -p "$ssh_dir"
chmod 700 "$ssh_dir"
if [ -z "$linked" ]; then
    touch "$authorized_keys"
    chmod 600 "$authorized_keys"
elif ! chmod 600 "$real_file" 2>/dev/null; then
    # In /etc/pve the path of a file decides its mode.
    log "The mode of '$real_file' cannot be changed, so it stays as it is."
fi

in_place=
if [ -z "$linked" ]; then
    output_file=$(mktemp "$ssh_dir/.authorized_keys.XXXXXX")
elif ! output_file=$(mktemp "${real_file%/*}/.authorized_keys.XXXXXX" 2>/dev/null); then
    in_place=1
    output_file=$(mktemp)
fi

cp "$new_file" "$output_file"
if [ -z "$linked" ]; then
    chmod 600 "$output_file"
    mv "$output_file" "$authorized_keys"
    output_file=
elif [ -z "$in_place" ] && mv -f "$output_file" "$real_file" 2>/dev/null; then
    # mktemp made it with mode 0600.
    output_file=
else
    # The folder of the real file does not allow a new file or the move. A kill or a power cut in the middle of the write
    # leaves the copy in ~/.ssh, so the line below names it. Ctrl-C waits until the write is done.
    backup_file=$(mktemp "$ssh_dir/.authorized_keys.backup.XXXXXX")
    cat "$real_file" > "$backup_file"
    log "Writing into '$real_file' itself. Until that is done, a copy of it is in '$backup_file'."
    trap '' 1 2 3 15
    if ! cat "$output_file" > "$real_file"; then
        cat "$backup_file" > "$real_file" || :
        if [ "$(cat "$real_file")" = "$(cat "$backup_file")" ]; then
            log_error "Could not write to '$real_file'. It is as it was before."
        else
            log_error "Could not write to '$real_file', and could not put it back. The copy is in '$backup_file'."
            backup_file=
        fi
        exit 1
    fi
    trap_signals
fi

while IFS= read -r line; do log "$line"; done <"$report_file"
