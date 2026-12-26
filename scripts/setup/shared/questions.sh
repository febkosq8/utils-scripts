#!/bin/sh
# Questions, lists to choose from, and the checks and lookups that two or more scripts use. Needs common.sh.
# https://github.com/febkosq8/utils-scripts
# The scripts in scripts/setup load this file. It does nothing on its own.
# Version: 1.5.0
# shellcheck disable=SC2034,SC2154 # The script and the other shared files set or read these.

# Questions need a terminal. Without one, or with --defaults, the default answer is used.
can_ask() {
    [ "$defaults" -eq 0 ] && ( : </dev/tty ) 2>/dev/null
}

# Usage: find_problem CHECK VALUE. CHECK is a function that prints what is wrong with VALUE, or nothing.
# The text goes into $problem. Options and questions share the CHECK functions.
find_problem() {
    case $2 in
        # Such as an arrow key, or a new line that would hide the rest from a check.
        *[[:cntrl:]]*) problem="Use plain text only, without arrow keys or new lines." ;;
        *) problem=$("$1" "$2") ;;
    esac
}

# Usage: check CHECK VALUE. Stops the script when VALUE is wrong.
check() {
    find_problem "$1" "$2"
    [ -z "$problem" ] || fail "$problem"
}

# Usage: check_given CHECK VALUE. The same, for an option that may have been left out.
check_given() {
    [ -z "$2" ] || check "$1" "$2"
}

# Reads the rest of a pasted key and drops it, so that no line of it answers a question or gets into an error. It stops after a
# second without input, as a paste can lack its last line. It has a shell of its own, which puts the terminal back at every end.
# shortcut: a paste that pauses for over a second gets through. Read on to the END line too if a slow connection needs it.
paste_drop() (
    paste_tty=$(stty -g </dev/tty) || exit 1
    trap 'stty "$paste_tty" </dev/tty' 0
    trap_signals
    stty -icanon -echo min 0 time 10 </dev/tty || exit 1
    while [ "$(dd bs=1024 count=1 </dev/tty | wc -c)" -gt 0 ]; do :; done
) 2>/dev/null

# Usage: ask QUESTION DEFAULT CHECK. Asks again until CHECK finds nothing wrong. The reply goes into $answer.
ask() {
    if ! can_ask; then
        answer=$2
        check "$3" "$answer"
        return 0
    fi
    while :; do
        state_flush
        # A question from ask_yes already shows its default, as the capital letter.
        if [ "$3" = check_yes ]; then printf '%s: ' "$1"; else printf '%s%s: ' "$1" "${2:+ [$2]}"; fi >/dev/tty
        read -r answer </dev/tty || fail "The terminal sent no more input."
        answer=${answer:-$2}
        case $answer in
            *-----BEGIN*)
                paste_drop || fail "A key was pasted, and the rest of it could not be skipped. Give the path of a key file, not the key itself."
                problem="That is a key, not an answer, so all of the paste was dropped. For a key, give the full path of its file." ;;
            *) find_problem "$3" "$answer" ;;
        esac
        [ -n "$problem" ] || break
        say ERROR "$problem" >&2
    done
    debug "Answer to \"$1\": ${answer:-none}"
}

check_yes() {
    case $1 in
        [Yy]|[Yy][Ee][Ss]|[Nn]|[Nn][Oo]) ;;
        *) printf "Answer y for yes or n for no, not '%s'.\n" "$1" ;;
    esac
}

# Usage: ask_yes QUESTION DEFAULT. DEFAULT is y or n, and shown as a capital. $answer becomes 1 for yes or 0 for no.
ask_yes() {
    case $2 in y) ask "$1 (Y/n)" y check_yes ;; *) ask "$1 (y/N)" n check_yes ;; esac
    case $answer in [Yy]*) answer=1 ;; *) answer=0 ;; esac
}

# Usage: ask_kept QUESTION NOW CHECK. For a list that may be empty. NOW is what an earlier run set. Enter keeps that.
ask_kept() {
    kept_check=$3
    if [ -n "$2" ]; then
        ask "$1. Enter keeps what is set now, none clears it" "$2" check_kept
        [ "$answer" != none ] || answer=
    else
        ask "$1. Leave empty for none" '' "$3"
    fi
}

check_kept() {
    [ "$1" = none ] || "$kept_check" "$1"
}

# Usage: only_one LIST. Prints the entry of LIST, one per line, when it is the only one and a question could be asked. As the
# default of choose, it is used right away.
only_one() {
    ! can_ask || [ "$(printf '%s\n' "$1" | wc -l)" -ne 1 ] || printf '%s\n' "$1"
}

check_number() {
    case $1 in
        ''|0*|*[!0-9]*|????*) ;;
        *) [ "$1" -gt "$tick_count" ] || return 0 ;;
    esac
    printf "Enter a number from 1 to '%s', not '%s'.\n" "$tick_count" "$1"
}

# Usage: choose QUESTION DEFAULT ENTRIES [HEADER]. Shows a list where one entry can be chosen. ENTRIES has one entry per
# line: the value, then an optional text. The value goes into $answer. With a tab behind the value, the row shows only the
# text behind the tab. HEADER is a line above the rows. A default that is the only entry is used right away.
choose() {
    answer=$2
    can_ask || return 0
    choose_values=$(printf '%s\n' "$3" | awk '{ if (!sub(/\t.*/, "")) $0 = $1; print }')
    tick_entries=$(printf '%s\n' "$3" | awk '{ sub(/^[^\t]*\t/, ""); print }')
    list_head=${4-}
    tick_count=$(printf '%s\n' "$3" | wc -l | tr -d ' ')
    tick_lines=$((tick_count + ${list_head:+1}+0))
    choose_default=$(printf '%s\n' "$choose_values" | awk -v want="$2" '$0 "" == want { print NR; exit }')
    if [ "$tick_count" -eq 1 ] && [ -n "$choose_default" ]; then
        log "$1: $answer. There is no other choice."
        return 0
    fi
    state_flush
    if tick_start 1; then
        tick_at=${choose_default:-1}
        tick_keys "$1" choose_rows
        answer=$tick_at
    else
        tick_at=0
        tick_width=9999
        choose_rows
        ask "$1. Number from 1 to '$tick_count'" "$choose_default" check_number
    fi
    answer=$(printf '%s\n' "$choose_values" | awk -v at="$answer" 'NR == at')
    log "$1: $answer"
}

# Prints the rows of choose: numbered when tick_at is 0, or else with a pointer at row tick_at. The default has a mark behind
# its first column, and the other columns move to the right when it needs the room. Without a header there are no columns, so
# the mark is at the end. A row that wraps would break the redraw, so it is cut to fit.
choose_rows() {
    printf '%s\n%s\n' "$list_head" "$tick_entries" | awk -v at="$tick_at" -v first="${choose_default:-0}" -v room=$((tick_width + 20)) \
        -v bold="$color_bold" -v dim="$color_dim" -v cyan="$color_cyan" -v off="$color_off" '
        NR == 1 { if (match($0, /  +/)) column = RSTART + RLENGTH - 1 }
        {
            # A row such as "Another port" has no other columns, and can be longer than the first one.
            name[NR] = $0
            if (column && substr($0, column - 1, 2) == "  ") { name[NR] = substr($0, 1, column); rest[NR] = substr($0, column + 1) }
            if (first > 0 && NR == first + 1) {
                sub(/ +$/, "", name[NR])
                name[NR] = name[NR] " (default)"
                if (rest[NR] != "") width = length(name[NR]) + 2
            }
        }
        END {
            if (width < column) width = column
            for (n = 1; n <= NR; n++) {
                text = substr(rest[n] == "" ? name[n] : sprintf("%-" width "s", name[n]) rest[n], 1, room)
                # The color comes after the cut, as its codes take no room.
                if (first > 0 && n == first + 1 && (mark = index(text, " (default)")))
                    text = substr(text, 1, mark) dim "(default)" off substr(text, mark + 10)
                if (n == 1) { if (text != "") printf "%" (at > 0 ? 4 : 5) "s%s\n", "", bold text off }
                else if (at == 0) printf "%3d) %s\n", n - 1, text
                else printf "%s %s\n", (n - 1 == at ? cyan "  >" off : "   "), text
            }
        }'
}

# Usage: choose_jump DIGIT. Moves to the row with that number. A second digit makes a number such as 12, if there is one.
choose_jump() {
    choose_typed=$choose_typed$1
    [ "$choose_typed" -le "$tick_count" ] || choose_typed=$1
    if [ "$choose_typed" -ge 1 ] && [ "$choose_typed" -le "$tick_count" ]; then tick_at=$choose_typed; else choose_typed=; fi
}

# Usage: table_rows HEADER ROWS. Lines up the columns of a list for choose or tick. HEADER has the column names, with | between
# them, such as 'User|ID|Home'. ROWS has one row per line, with a tab between the cells. The first cell is the value of the
# row, without spaces. The header goes into $table_head and the rows into $table_body.
table_rows() {
    table_body=$(printf '%s\n%s\n' "$1" "$2" | awk '
        NR == 1 { gsub(/[|]/, "\t") }
        {
            row[NR] = $0
            cells = split($0, cell, "\t")
            for (i = 1; i <= cells; i++) if (length(cell[i]) > width[i]) width[i] = length(cell[i])
        }
        END {
            for (n = 1; n <= NR; n++) {
                cells = split(row[n], cell, "\t")
                line = ""
                for (i = 1; i <= cells; i++) line = line sprintf("%-" (width[i] + 2) "s", cell[i])
                sub(/ +$/, "", line)
                print line
            }
        }')
    table_head=$(printf '%s\n' "$table_body" | head -n 1)
    table_body=$(printf '%s\n' "$table_body" | tail -n +2)
}

# Usage: tick QUESTION TICKED ENTRIES CHECK [HEADER] [VALUES] [EDITS]. Shows a list where several entries can be ticked. TICKED has the
# values that start ticked. ENTRIES has one entry per line: the value, then a text. A tab in the text starts a second line on the
# screen. HEADER is a line above the rows. With it, the rows are shown as they are, so line them up first, such as with
# table_rows. VALUES has one word for each entry, for rows that do not start with their value. The ticked values go into $answer.
# EDITS, also an empty one, makes it a table of settings. It has the values of the rows that show a setting such as a port. Their box
# says edit when ticked, and else keep. The box of every other row says on or off.
tick() {
    tick_on=" $2 "
    tick_settings=${7+1}
    tick_edits=" ${7-} "
    list_head=${5-}
    tick_values=${6:-$(printf '%s\n' "$3" | cut -d ' ' -f 1)}
    tick_count=$(printf '%s\n' "$3" | wc -l | tr -d ' ')
    tick_tab=$(printf '\t')
    tick_lines=$(printf '%s\n' "$3" | tr '\t' '\n' | wc -l | tr -d ' ')
    # Two lines are for long texts, so then the column of the values is small.
    tick_column=15
    [ "$tick_lines" -eq "$tick_count" ] || tick_column=5
    tick_lines=$((tick_lines + ${list_head:+1}+0))
    tick_entries=$3
    [ -n "$list_head" ] || tick_entries=$(printf '%s\n' "$3" | awk -v column="$tick_column" '{
        name = $1
        sub(/^[^ ]+ */, "")
        printf "%-" column "s %s\n", name, $0
    }')
    while :; do
        if can_ask; then
            state_flush
            if tick_start 2; then
                tick_at=1
                tick_keys "$1" tick_rows
            else
                tick_numbers "$1"
            fi
        fi
        answer=
        for tick_name in $tick_values; do
            case $tick_on in *" $tick_name "*) answer="$answer${answer:+ }$tick_name" ;; esac
        done
        find_problem "$4" "$answer"
        [ -n "$problem" ] || break
        can_ask || fail "$problem"
        say ERROR "$problem" >&2
    done
    ! can_ask || debug "Ticked, on or edit for \"$1\": ${answer:-none}"
}

# Usage: tick_start HELP_LINES. Lets the script read single keys. Returns 1 when this terminal cannot do that, or is too
# small for the list with its question and HELP_LINES lines of help. A status line on the last row, as in
# proxmox/ubuntu-container.sh, takes a row too.
tick_start() {
    case ${TERM:-dumb} in dumb|unknown) return 1 ;; esac
    tick_size=$(stty size </dev/tty 2>/dev/null) && tick_tty=$(stty -g </dev/tty 2>/dev/null) || return 1
    # Some terminals, such as serial ones, report a size of 0.
    [ "${tick_size% *}" -eq 0 ] || [ "${tick_size% *}" -gt $((tick_lines + 1 + $1 + ${status_pid:+1}+0)) ] || return 1
    [ "${tick_size#* }" -eq 0 ] || [ "${tick_size#* }" -gt 26 ] || return 1
    # The signals end the script through this too, as set in state_start.
    trap 'state_rc=$?; tick_restore; state_end "$state_rc"' 0
    # A read ends after a second without a key, so a signal never has to wait for one.
    if ! stty -icanon -echo min 0 time 10 susp undef </dev/tty 2>/dev/null; then
        tick_restore
        trap state_end 0
        return 1
    fi
    printf '\033[?25l' >/dev/tty
}

# Puts the terminal back as it was, with the cursor visible. It has a shell of its own, as bash keeps text that a closed terminal
# did not take, and would print it later in another place.
tick_restore() {
    (stty "$tick_tty" </dev/tty && printf '\033[?25h' >/dev/tty) 2>/dev/null || :
}

# Prints the rows: numbered when tick_at is 0, or else with a pointer at row tick_at. A row that wraps would break the
# redraw, so it is cut to fit.
tick_rows() {
    tick_n=0
    # The boxes of a table of settings are 3 wider.
    tick_room=$((tick_width + 17 - ${tick_settings:+3}+0))
    [ -z "$list_head" ] || printf '%*s%s%.*s%s\n' $((8 + ${tick_settings:+3}+0)) '' "$color_bold" "$tick_room" "$list_head" "$color_off"
    # shellcheck disable=SC2086 # One word for each row.
    set -- $tick_values
    while IFS= read -r tick_text; do
        tick_n=$((tick_n + 1))
        tick_name=$1
        shift
        tick_mark=' ' tick_gap='' tick_head='   '
        case ${tick_settings:-0}$tick_edits in
            0*) ;;
            *" $tick_name "*) tick_mark=keep ;;
            *) tick_mark=off tick_gap=' ' ;;
        esac
        case $tick_on in
            *" $tick_name "*)
                case $tick_mark in ' ') tick_mark=x ;; keep) tick_mark=edit ;; off) tick_mark=on tick_gap='  ' ;; esac
                tick_mark=$color_cyan$tick_mark$color_off ;;
        esac
        if [ "$tick_at" -eq 0 ]; then
            tick_head=$(printf '%3s' "$tick_n)")
        elif [ "$tick_at" -eq "$tick_n" ]; then
            tick_head="$color_cyan  >$color_off"
        fi
        printf '%s [%s]%s %.*s\n' "$tick_head" "$tick_mark" "$tick_gap" "$tick_room" "${tick_text%%"$tick_tab"*}"
        case $tick_text in
            *"$tick_tab"*) printf '%*s%.*s\n' $((tick_column + 9)) '' $((tick_room - tick_column - 1)) "${tick_text#*"$tick_tab"}" ;;
        esac
    done <<EOF
$tick_entries
EOF
}

# Usage: tick_flip ROW. Ticks the row, or unticks it.
tick_flip() {
    # shellcheck disable=SC2086 # One word for each row.
    tick_name=$(printf '%s\n' $tick_values | sed -n "${1}p")
    case $tick_on in
        *" $tick_name "*) tick_on="${tick_on%%" $tick_name "*} ${tick_on#*" $tick_name "}" ;;
        *) tick_on="$tick_on$tick_name " ;;
    esac
}

# Ticks every row.
tick_all() {
    # shellcheck disable=SC2086 # One word for each row.
    tick_on=" $(printf '%s ' $tick_values)"
}

# Usage: tick_keys QUESTION ROWS. Call it after tick_start. Reads keys until Enter, and then puts the terminal back. ROWS is
# the function that prints the rows: tick_rows, or choose_rows for a list where row tick_at is the answer.
tick_keys() {
    tick_esc=$(printf '\033') tick_cr=$(printf '\r') tick_eot=$(printf '\004')
    tick_seq=
    choose_typed=
    tick_width=${tick_size#* }
    [ "$tick_width" -gt 0 ] || tick_width=80
    printf '%s\n' "$1" >/dev/tty
    if [ "$2" = tick_rows ] && [ -n "$tick_settings" ]; then
        printf '%.*s\n' "$tick_width" '[Up/Down] Move   [Space] Switch   [Enter] Accept'
        [ "$tick_edits" = '  ' ] || printf '%.*s\n' "$tick_width" 'keep uses the value shown. With edit, the script asks for another one.'
    elif [ "$2" = tick_rows ]; then
        printf '%.*s\n' "$tick_width" '[Up/Down] Move   [Space] Select   [Enter] Accept' \
            "$tick_width" '[A] Select all   [C] Clear all selection'
    else
        printf '%.*s\n' "$tick_width" '[Up/Down] Move   [Enter] Accept'
    fi >/dev/tty
    tick_up=
    while :; do
        tick_width=$(stty size </dev/tty 2>/dev/null | cut -d ' ' -f 2)
        [ "${tick_width:-0}" -gt 26 ] || tick_width=80
        tick_width=$((tick_width - 26))
        # In one go, as a status line can be drawn at the same time.
        tick_screen=$("$2")
        printf '%s%s\n' "$tick_up" "$tick_screen" >/dev/tty
        # For the next time: up to the first row, and take the old rows out. What is on the rows below stays.
        tick_up=$(printf '\033[%sA\r\033[%sM' "$tick_lines" "$tick_lines")
        while :; do
            # The x keeps a new line, which $() would drop. Without a key, only the x comes back.
            tick_key=$(dd bs=1 count=1 </dev/tty 2>/dev/null && echo x) || fail "The terminal was closed."
            tick_key=${tick_key%x}
            tick_seq=${tick_key:+$tick_seq$tick_key}
            case $2:$tick_seq in
                # Part of an arrow key. The rest follows.
                *:"$tick_esc"|*:"${tick_esc}["|*:"${tick_esc}O") continue ;;
                *:"${tick_esc}[A"|*:"${tick_esc}OA") choose_typed=; tick_at=$((tick_at > 1 ? tick_at - 1 : tick_count)) ;;
                *:"${tick_esc}[B"|*:"${tick_esc}OB") choose_typed=; tick_at=$((tick_at < tick_count ? tick_at + 1 : 1)) ;;
                'tick_rows: ') tick_flip "$tick_at" ;;
                tick_rows:[Aa]) [ -n "$tick_settings" ] || tick_all ;;
                tick_rows:[Cc]) [ -n "$tick_settings" ] || tick_on=' ' ;;
                choose_rows:[0-9]) choose_jump "$tick_seq" ;;
                *:"$tick_cr"|*:'
') tick_restore; trap state_end 0; return 0 ;;
                *:"$tick_eot") fail "The terminal sent no more input." ;;
                *) tick_seq=; continue ;;
            esac
            tick_seq=
            break
        done
    done
}

check_tick_numbers() {
    case $1 in
        [Aa][Ll][Ll]|[Nn][Oo][Nn][Ee]) [ -n "$tick_settings" ] || return 0 ;;
        *[!0-9\ ]*) ;;
        *)
            for tick_n in $1; do
                case $tick_n in
                    0*|????*) tick_n=0; break ;;
                    *) [ "$tick_n" -le "$tick_count" ] || { tick_n=0; break; } ;;
                esac
            done
            [ "${tick_n:-1}" = 0 ] || return 0 ;;
    esac
    tick_words=', or all or none'
    [ -z "$tick_settings" ] || tick_words=
    printf "Enter numbers from 1 to '%s', separated by spaces%s, not '%s'.\n" "$tick_count" "$tick_words" "$1"
}

# The same list for a terminal without single keys. Typed numbers tick and untick, all ticks every row and none clears them.
# A table of settings has no all and none.
tick_numbers() {
    tick_at=0
    tick_width=200
    tick_help='Numbers to tick or untick, or all or none. Enter accepts'
    [ -z "$tick_settings" ] || tick_help='Numbers of the rows to switch. Enter accepts'
    while :; do
        tick_rows
        ask "$1. $tick_help" '' check_tick_numbers
        case $answer in
            '') return 0 ;;
            [Aa]*) tick_all ;;
            [Nn]*) tick_on=' ' ;;
            *) for tick_n in $answer; do tick_flip "$tick_n"; done ;;
        esac
    done
}

# For a list where every answer is fine.
check_anything() {
    :
}

# Usage: in_range NUMBER MIN MAX.
in_range() {
    case $1 in ''|0?*|*[!0-9]*|??????????*) return 1 ;; esac
    [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}

# Four numbers from 0 to 255 with no zero in front, as in RFC 3986, section 3.2.2.
is_ipv4() {
    printf '%s\n' "$1" | grep -Eq '^((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])$'
}

# Eight groups of up to four hex digits, or fewer with one :: in them.
# shortcut: refuses the form that ends in an IPv4 address, such as ::ffff:1.2.3.4. Add it if someone needs it.
is_ipv6() {
    printf '%s\n' "$1" | awk -F: '
        /[^0-9A-Fa-f:]/ || /:::/ || /::.*::/ || /^:[^:]/ || /[^:]:$/ { exit 1 }
        {
            for (i = 1; i <= NF; i++) { if (length($i) > 4) exit 1; if ($i != "") groups++ }
            exit !(/::/ ? groups <= 7 : groups == 8)
        }'
}

# An address, a slash and the bits, such as 192.168.1.0/24.
is_range() {
    case $1 in */*) ;; *) return 1 ;; esac
    if is_ipv4 "${1%/*}"; then in_range "${1##*/}" 0 32; else is_ipv6 "${1%/*}" && in_range "${1##*/}" 0 128; fi
}

check_addresses() {
    set -f
    for address in $1; do
        if is_ipv4 "$address" || is_ipv6 "$address" || is_range "$address"; then continue; fi
        printf "Not an address or range: '%s'. Use one such as 192.168.1.5 or 192.168.1.0/24.\n" "$address"
        return 0
    done
}

# Usage: check_ports PORT,PORT. TCP, or UDP with /udp behind the number.
check_ports() {
    # The extra comma keeps an empty last entry, so that it is refused too.
    ports="$1,"
    set -f
    IFS=,
    for port in $ports; do
        in_range "${port%/udp}" 1 65535 && continue
        printf "Not a port: '%s'. Use numbers from 1 to 65535, separated by commas, with /udp behind a number for UDP.\n" "$port"
        return 0
    done
}

check_time() {
    [ -z "$1" ] || printf '%s\n' "$1" | grep -Eq '^([01][0-9]|2[0-3]):[0-5][0-9]$' ||
        printf "Not a time: '%s'. Use <hour>:<minute>, for example 03:30.\n" "$1"
}

check_version() {
    printf '%s\n' "$1" | grep -Eq '^(lts/(\*|[a-z]+)|node|v?[0-9]+(\.[0-9]+){0,2})$' ||
        printf "Not a Node.js version: '%s'. Use a number such as 24, or lts/* for the newest long-term version.\n" "$1"
}

home_of() {
    getent passwd "$1" | cut -d: -f6
}

# Lists the users that people log in with.
login_users() {
    getent passwd | awk -F: '$3 >= 1000 && $3 < 60000 { print $1 }'
}

# Reads user names, one per line, and prints rows for table_rows 'User|ID|Home'.
user_rows() {
    while read -r name; do getent passwd "$name" | awk -F: '{ print $1 "\t" $3 "\t" $6 }'; done
}

# Lists the users who have an SSH key.
key_users() {
    getent passwd | while IFS=: read -r name _ _ _ _ home _; do
        ! grep -Eq '^[^#]*(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' "$home/.ssh/authorized_keys" 2>/dev/null || printf '%s\n' "$name"
    done
}

# Lists the network interfaces and their addresses, without the ones of containers and virtual machines.
interfaces_list() {
    ip -br addr show | awk '{ sub(/@.*/, "", $1) } $1 != "lo" && $1 !~ /^(veth|fwbr|fwpr|fwln|tap[0-9]+i)/ { print }'
}

# The same, as rows for table_rows 'Interface|State|Addresses'.
interface_rows() {
    interfaces_list | awk '{ row = $1 "\t" $2 "\t"; $1 = $2 = ""; sub(/^ +/, ""); print row $0 }'
}

# The loader checks this last line, so a file that was cut off is never used.
# <--Febkosq8 questions.sh - end-->
