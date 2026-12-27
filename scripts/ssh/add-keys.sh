#!/bin/sh
# Adds this repository's SSH keys to a marked block in ~/.ssh/authorized_keys without duplicates.
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/add-keys.sh | sh -s --
set -eu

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
key_file=$(mktemp)
trap 'rm -f "$key_file"' 0
keys_url='https://github.com/febkosq8/utils-scripts/releases/latest/download/ssh-keys.pub'
# The start and end lines of the block have this address in them. It must stay as it is, or a rerun does not find an older block.
marker_url='https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/ssh/ssh-keys.pub'

log "Downloading public keys from GitHub."
if ! curl -fsSL "$keys_url" -o "$key_file"; then
    log_error "Could not download public keys."
    exit 1
fi
if [ ! -s "$key_file" ]; then
    log_error "The downloaded public-key file is empty."
    exit 1
fi
log "Public keys downloaded."

ssh_dir="${HOME}/.ssh"
authorized_keys="${ssh_dir}/authorized_keys"
begin_marker_prefix='# <-- BEGIN '
begin_marker_suffix=" keys from $marker_url -->"
end_marker_prefix="# <-- END keys from $marker_url | Last sync: "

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

# With such a line missing or doubled, it is not clear which lines are your own.
if [ -f "$authorized_keys" ] && ! awk '
    /^# <--Febkosq8 .* keys - start-->$/ { if (inside != "") exit bad = 1; inside = $2 " " $3 }
    /^# <--Febkosq8 .* keys - end-->$/ { if (inside != $2 " " $3) exit bad = 1; inside = "" }
    END { exit bad || inside != "" }
' "$authorized_keys"; then
    log_error "The start and end lines of a Febkosq8 block in '$authorized_keys' do not match up. Fix them by hand first."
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

remaining_file=
after_file=
own_file=
old_file=
managed_file=
output_file=
backup_file=
cleanup() {
    rm -f "$key_file"
    [ -z "$remaining_file" ] || rm -f "$remaining_file"
    [ -z "$after_file" ] || rm -f "$after_file"
    [ -z "$own_file" ] || rm -f "$own_file"
    [ -z "$old_file" ] || rm -f "$old_file"
    [ -z "$managed_file" ] || rm -f "$managed_file"
    [ -z "$output_file" ] || rm -f "$output_file"
    [ -z "$backup_file" ] || rm -f "$backup_file"
}
trap cleanup 0

remaining_file=$(mktemp)
after_file=$(mktemp)
own_file=$(mktemp)
old_file=$(mktemp)
managed_file=$(mktemp)
in_place=
if [ -z "$linked" ]; then
    output_file=$(mktemp "$ssh_dir/.authorized_keys.XXXXXX")
elif ! output_file=$(mktemp "${real_file%/*}/.authorized_keys.XXXXXX" 2>/dev/null); then
    in_place=1
    output_file=$(mktemp)
fi

# The block gets every key of this repository, except those on your own lines, also when such a line limits the key, such
# as with from=. Only a key that is in the block already stays next to a line like that, as removing it would take a login
# away. Your lines stay as they are. The GitHub and URL blocks of create-user.sh lose the keys of this repository, so each
# is in the file once. It must be in this block and not in those, as those can drop a key on a later run.
# own_file gets the keys on your own lines, with "plain" in front for a line without options too. old_file gets the ones
# that were in a block, with "moved" in front for one in a GitHub or URL block too.
# The file is read twice: first to see which keys are outside of this block.
awk -v keys="$key_file" -v own="$own_file" -v old="$old_file" -v remaining="$remaining_file" -v after="$after_file" \
    -v begin_prefix="$begin_marker_prefix" -v begin_suffix="$begin_marker_suffix" -v end_prefix="$end_marker_prefix" '
    function put(line) {
        if (placed) {
            print line >> after
        } else {
            print line >> remaining
            last = line
        }
    }
    BEGIN {
        while ((getline line < keys) > 0) {
            split(line, fields)
            if (fields[1] != "" && fields[2] != "")
                wanted[fields[1] SUBSEP fields[2]] = 1
        }
        close(keys)
    }
    FNR == 1 { pass++; mine = 0 }
    # The block stays where it is: lines below its start line go to the after file.
    index($0, begin_prefix) == 1 && substr($0, length($0) - length(begin_suffix) + 1) == begin_suffix {
        placed = pass == 2
        mine = 1
        other = 0
        next
    }
    index($0, end_prefix) == 1 { mine = 0; next }
    {
        id = $1 SUBSEP $2
        is_plain = $1 ~ /^(ssh|ecdsa|sk)-/
    }
    pass == 1 { if (!mine && is_plain) outside[id] = 1; next }
    mine && (id in wanted) { print $1, $2 >> old; next }
    # Anything else in this block, such as a key that this repository dropped or a line with options, moves below it and
    # counts as your own. A key that is outside of this block too does not need that.
    mine && is_plain && (id in outside) { next }
    mine && is_plain { outside[id] = 1 }
    # The start line of another block waits for the first line that stays, so a block without any goes away.
    !mine && /^# <--Febkosq8 .* keys - start-->$/ { other = 1; start_line = $0; next }
    !mine && /^# <--Febkosq8 .* keys - end-->$/ {
        if (start_line == "") put($0)
        other = 0
        start_line = ""
        next
    }
    other && (id in wanted) {
        print $1, $2 >> old
        print "moved", $1, $2 >> old
        moved[id] = 1
        next
    }
    other && start_line != "" { put(start_line); start_line = "" }
    {
        if (!other && $0 !~ /^[[:space:]]*#/) {
            for (i = 1; i < NF; i++) {
                if (($i SUBSEP $(i + 1)) in wanted) {
                    print $i, $(i + 1) >> own
                    if (i == 1) {
                        print "plain", $i, $(i + 1) >> own
                        own_plain[id] = 1
                    }
                    found[$i SUBSEP $(i + 1)] = 1
                }
            }
        }
        put($0)
    }
    END {
        # An empty line above a new block, if there will be one.
        for (id in wanted) if (!(id in found) || ((id in moved) && !(id in own_plain))) missing = 1
        if (!placed && missing && last != "") print "" >> remaining
    }
' "$authorized_keys" "$authorized_keys"

added=0
already_present=0
key_number=0
while IFS= read -r key || [ -n "$key" ]; do
    [ -n "$key" ] || continue
    key_number=$((key_number + 1))
    key_type=${key%% *}
    key_data=${key#* }
    key_data=${key_data%% *}
    log "Key #$key_number: $key_type $key_data"
    in_block=0
    ! grep -Fxq -e "$key_type $key_data" "$old_file" || in_block=1
    if grep -Fxq -e "plain $key_type $key_data" "$own_file" || grep -Fq -e "$key_type $key_data" "$managed_file"; then
        :
    elif [ "$in_block" -eq 1 ] || ! grep -Fxq -e "$key_type $key_data" "$own_file"; then
        printf '%s\n' "$key" >> "$managed_file"
    fi
    if [ "$in_block" -eq 1 ] || grep -Fxq -e "$key_type $key_data" "$own_file"; then
        already_present=$((already_present + 1))
        log "Status #$key_number: already present"
    else
        added=$((added + 1))
        log "Status #$key_number: added"
    fi
done < "$key_file"

moved_count=$(grep '^moved ' "$old_file" | sort -u | wc -l | tr -d ' ')
[ "$moved_count" -eq 0 ] ||
    log "Keys taken out of the GitHub and URL blocks, so that each is in the file once: $moved_count."

cat "$remaining_file" > "$output_file"
if [ -s "$managed_file" ]; then
    last_sync=$(utc_time)
    log "Writing marked SSH key block."
    key_count=$(wc -l < "$managed_file" | tr -d ' ')
    printf '%s\n' "$begin_marker_prefix$key_count$begin_marker_suffix" >> "$output_file"
    cat "$managed_file" >> "$output_file"
    printf '%s%s -->\n' "$end_marker_prefix" "$last_sync" >> "$output_file"
fi
cat "$after_file" >> "$output_file"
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
    trap '' 1 2 15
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
    trap - 1 2 15
fi

log "Finished: keys added: $added, already there: $already_present."
