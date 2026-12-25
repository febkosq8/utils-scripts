#!/bin/sh
# Adds this repository's SSH keys to a marked block in ~/.ssh/authorized_keys without duplicates.
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/ssh/add-keys.sh | sh
set -eu

log() {
    printf '[add-ssh-keys] %s\n' "$*"
}

log_error() {
    printf '[add-ssh-keys] ERROR: %s\n' "$*" >&2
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

log "Updating $authorized_keys."
mkdir -p "$ssh_dir"
touch "$authorized_keys"
chmod 700 "$ssh_dir"
chmod 600 "$authorized_keys"

remaining_file=
after_file=
managed_file=
output_file=
cleanup() {
    rm -f "$key_file"
    [ -z "$remaining_file" ] || rm -f "$remaining_file"
    [ -z "$after_file" ] || rm -f "$after_file"
    [ -z "$managed_file" ] || rm -f "$managed_file"
    [ -z "$output_file" ] || rm -f "$output_file"
}
trap cleanup 0

remaining_file=$(mktemp)
after_file=$(mktemp)
managed_file=$(mktemp)
output_file=$(mktemp "$ssh_dir/.authorized_keys.XXXXXX")

awk -v keys="$key_file" -v managed="$managed_file" -v remaining="$remaining_file" -v after="$after_file" \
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
        substr($0, length($0) - length(begin_suffix) + 1) == begin_suffix) { placed = 1; next }
    index($0, end_prefix) == 1 { next }
    {
        for (i = 1; i < NF; i++) {
            if (($i SUBSEP $(i + 1)) in wanted) {
                print >> managed
                next
            }
        }
        if (placed) {
            print >> after
        } else {
            print >> remaining
            last = $0
        }
    }
    END { if (!placed && last != "") print "" >> remaining }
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
    if ! awk -v type="$key_type" -v data="$key_data" \
        '{ for (i = 1; i < NF; i++) if ($i == type && $(i + 1) == data) found = 1 }
        END { exit !found }' \
        "$managed_file"; then
        printf '%s\n' "$key" >> "$managed_file"
        added=$((added + 1))
        log "Status #$key_number: added"
    else
        already_present=$((already_present + 1))
        log "Status #$key_number: already present"
    fi
done < "$key_file"

cat "$remaining_file" > "$output_file"
if [ -s "$managed_file" ]; then
    last_sync=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
    log "Writing marked SSH key block."
    printf '%s\n' "$begin_marker" >> "$output_file"
    cat "$managed_file" >> "$output_file"
    printf '%s%s -->\n' "$end_marker_prefix" "$last_sync" >> "$output_file"
fi
cat "$after_file" >> "$output_file"
chmod 600 "$output_file"
mv "$output_file" "$authorized_keys"
output_file=

log "Finished: added $added key(s); $already_present already present."
