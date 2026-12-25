#!/bin/sh
# Adds this repository's SSH keys to a marked block in ~/.ssh/authorized_keys without duplicates.
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/ssh/add-keys.sh | sh -s --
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
keys_url='https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/ssh/ssh-keys.pub'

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

key_count=$(awk 'NF >= 2 {
    identity = $1 SUBSEP $2
    if (!(identity in seen)) {
        seen[identity] = 1
        count++
    }
}
END { print count + 0 }' "$key_file")
ssh_dir="${HOME}/.ssh"
authorized_keys="${ssh_dir}/authorized_keys"
begin_marker_prefix='# <-- BEGIN '
begin_marker_suffix=" keys from $keys_url -->"
begin_marker="${begin_marker_prefix}${key_count}${begin_marker_suffix}"
end_marker_prefix="# <-- END keys from $keys_url | Last sync: "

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
touch "$authorized_keys"
chmod 700 "$ssh_dir"
chmod 600 "$authorized_keys"

remaining_file=
after_file=
own_file=
old_file=
managed_file=
output_file=
cleanup() {
    rm -f "$key_file"
    [ -z "$remaining_file" ] || rm -f "$remaining_file"
    [ -z "$after_file" ] || rm -f "$after_file"
    [ -z "$own_file" ] || rm -f "$own_file"
    [ -z "$old_file" ] || rm -f "$old_file"
    [ -z "$managed_file" ] || rm -f "$managed_file"
    [ -z "$output_file" ] || rm -f "$output_file"
}
trap cleanup 0

remaining_file=$(mktemp)
after_file=$(mktemp)
own_file=$(mktemp)
old_file=$(mktemp)
managed_file=$(mktemp)
output_file=$(mktemp "$ssh_dir/.authorized_keys.XXXXXX")

# The block gets every key of this repository, except those on your own lines, also when such a line limits the key, such
# as with from=. Only a key that is in the block already stays next to a line like that, as removing it would take a login
# away. Your lines and the blocks of other Febkosq8 scripts stay as they are. A key in such a block does not count, as that
# block can drop it on a later run.
# own_file gets the keys on your own lines, with "plain" in front for a line without options too. old_file gets the ones
# that were in this block.
awk -v keys="$key_file" -v own="$own_file" -v old="$old_file" -v remaining="$remaining_file" -v after="$after_file" \
    -v begin="$begin_marker" -v begin_prefix="$begin_marker_prefix" \
    -v begin_suffix="$begin_marker_suffix" -v end_prefix="$end_marker_prefix" '
    BEGIN {
        while ((getline line < keys) > 0) {
            split(line, fields)
            if (fields[1] != "" && fields[2] != "")
                wanted[fields[1] SUBSEP fields[2]] = 1
        }
        close(keys)
    }
    # The block stays where it is: lines below its start line go to the after file.
    $0 == begin || (index($0, begin_prefix) == 1 &&
        substr($0, length($0) - length(begin_suffix) + 1) == begin_suffix) { placed = 1; mine = 1; other = 0; next }
    index($0, end_prefix) == 1 { mine = 0; next }
    # Anything else in this block, such as a line with options, moves below it and counts as your own.
    mine && (($1 SUBSEP $2) in wanted) { print $1, $2 >> old; next }
    !mine && /^# <--Febkosq8 .* keys - start-->$/ { other = 1 }
    !mine && /^# <--Febkosq8 .* keys - end-->$/ { other = 0 }
    {
        if (!other && $0 !~ /^[[:space:]]*#/) {
            for (i = 1; i < NF; i++) {
                if (($i SUBSEP $(i + 1)) in wanted) {
                    print $i, $(i + 1) >> own
                    if (i == 1) print "plain", $i, $(i + 1) >> own
                    found[$i SUBSEP $(i + 1)] = 1
                }
            }
        }
        if (placed) {
            print >> after
        } else {
            print >> remaining
            last = $0
        }
    }
    END {
        # An empty line above a new block, if there will be one.
        for (id in wanted) if (!(id in found)) missing = 1
        if (!placed && missing && last != "") print "" >> remaining
    }
' "$authorized_keys"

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

cat "$remaining_file" > "$output_file"
if [ -s "$managed_file" ]; then
    last_sync=$(utc_time)
    log "Writing marked SSH key block."
    printf '%s\n' "$begin_marker" >> "$output_file"
    cat "$managed_file" >> "$output_file"
    printf '%s%s -->\n' "$end_marker_prefix" "$last_sync" >> "$output_file"
fi
cat "$after_file" >> "$output_file"
chmod 600 "$output_file"
mv "$output_file" "$authorized_keys"
output_file=

log "Finished: keys added: $added, already there: $already_present."
