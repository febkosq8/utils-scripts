#!/bin/sh
# Questions, lists to choose from, and the checks and lookups that two or more scripts use. Needs common.sh.
# https://github.com/febkosq8/utils-scripts
# The scripts in scripts/setup load this file. It does nothing on its own.
# Version: 1.1.0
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

# Usage: ask QUESTION DEFAULT CHECK. Asks again until CHECK finds nothing wrong. The reply goes into $answer.
ask() {
    if ! can_ask; then
        answer=$2
        check "$3" "$answer"
        return 0
    fi
    while :; do
        state_flush
        printf '%s%s: ' "$1" "${2:+ [$2]}" >/dev/tty
        read -r answer </dev/tty || fail "The terminal sent no more input."
        answer=${answer:-$2}
        find_problem "$3" "$answer"
        [ -n "$problem" ] || break
        say ERROR "$problem" >&2
    done
    debug "Answer to \"$1\": ${answer:-none}"
}

check_yes() {
    case $1 in
        [Yy]|[Yy][Ee][Ss]|[Nn]|[Nn][Oo]) ;;
        *) printf 'Answer y for yes or n for no, not: %s\n' "$1" ;;
    esac
}

# Usage: ask_yes QUESTION DEFAULT. DEFAULT is y or n. $answer becomes 1 for yes or 0 for no.
ask_yes() {
    ask "$1 (y/n)" "$2" check_yes
    case $answer in [Yy]*) answer=1 ;; *) answer=0 ;; esac
}

check_number() {
    case $1 in
        ''|0*|*[!0-9]*|????*) ;;
        *) [ "$1" -gt "$choose_count" ] || return 0 ;;
    esac
    printf 'Enter a number from 1 to %s, not: %s\n' "$choose_count" "${1:-nothing}"
}

# Usage: choose QUESTION DEFAULT ENTRIES. Shows a numbered list and takes a number. ENTRIES has one entry per line:
# the value, then an optional text. The value goes into $answer. A default that is the only entry is used right away.
choose() {
    answer=$2
    can_ask || return 0
    choose_count=$(printf '%s\n' "$3" | wc -l | tr -d ' ')
    choose_default=$(printf '%s\n' "$3" | awk -v want="$2" '$1 "" == want { print NR; exit }')
    if [ "$choose_count" -eq 1 ] && [ -n "$choose_default" ]; then
        log "$1: $answer. There is no other choice."
        return 0
    fi
    printf '%s\n' "$3" | awk -v at="$choose_default" '{ printf "%3d) %s%s\n", NR, $0, (NR == at ? " (default)" : "") }'
    ask "$1. Number from 1 to $choose_count" "$choose_default" check_number
    answer=$(printf '%s\n' "$3" | awk -v at="$answer" 'NR == at { print $1 }')
    debug "Chosen: $answer"
}

# Usage: tick QUESTION TICKED ENTRIES CHECK. Shows a list where several entries can be ticked. TICKED has the values that
# start ticked. ENTRIES has one entry per line: the value, then a text. The ticked values go into $answer.
tick() {
    tick_on=" $2 "
    tick_entries=$3
    tick_count=$(printf '%s\n' "$3" | wc -l | tr -d ' ')
    while :; do
        if can_ask; then
            state_flush
            if tick_start; then
                tick_keys "$1"
                tick_restore
                trap state_end 0
            else
                tick_numbers "$1"
            fi
        fi
        answer=
        for tick_name in $(printf '%s\n' "$3" | cut -d ' ' -f 1); do
            case $tick_on in *" $tick_name "*) answer="$answer${answer:+ }$tick_name" ;; esac
        done
        find_problem "$4" "$answer"
        [ -n "$problem" ] || break
        can_ask || fail "$problem"
        say ERROR "$problem" >&2
    done
    ! can_ask || debug "Ticked for \"$1\": ${answer:-none}"
}

# Lets the script read single keys. Returns 1 when this terminal cannot do that, or is too small for the list.
tick_start() {
    case ${TERM:-dumb} in dumb|unknown) return 1 ;; esac
    tick_size=$(stty size </dev/tty 2>/dev/null) && tick_tty=$(stty -g </dev/tty 2>/dev/null) || return 1
    # Some terminals, such as serial ones, report a size of 0.
    [ "${tick_size% *}" -eq 0 ] || [ "${tick_size% *}" -gt $((tick_count + 2)) ] || return 1
    [ "${tick_size#* }" -eq 0 ] || [ "${tick_size#* }" -gt 26 ] || return 1
    trap 'state_rc=$?; tick_restore; state_end "$state_rc"' 0
    trap 'exit 1' HUP INT TERM
    # A read ends after a second without a key, so a signal never has to wait for one.
    if ! stty -icanon -echo min 0 time 10 susp undef </dev/tty 2>/dev/null; then
        tick_restore
        trap state_end 0
        return 1
    fi
    printf '\033[?25l' >/dev/tty
}

# Puts the terminal back as it was, with the cursor visible.
tick_restore() {
    { stty "$tick_tty" </dev/tty && printf '\033[?25h' >/dev/tty; } 2>/dev/null || :
}

# Prints the rows: numbered when tick_at is 0, or else with a pointer at row tick_at.
tick_rows() {
    tick_n=0
    while read -r tick_name tick_text; do
        tick_n=$((tick_n + 1))
        tick_mark=' ' tick_head=' '
        case $tick_on in *" $tick_name "*) tick_mark=x ;; esac
        if [ "$tick_at" -eq 0 ]; then tick_head="$tick_n)"; elif [ "$tick_at" -eq "$tick_n" ]; then tick_head='>'; fi
        # A row that wraps would break the redraw, so the text is cut to fit.
        printf '%3s [%s] %-15s %.*s\n' "$tick_head" "$tick_mark" "$tick_name" "$tick_width" "$tick_text"
    done <<EOF
$tick_entries
EOF
}

# Usage: tick_flip ROW. Ticks the row, or unticks it.
tick_flip() {
    tick_name=$(printf '%s\n' "$tick_entries" | awk -v at="$1" 'NR == at { print $1 }')
    case $tick_on in
        *" $tick_name "*) tick_on="${tick_on%%" $tick_name "*} ${tick_on#*" $tick_name "}" ;;
        *) tick_on="$tick_on$tick_name " ;;
    esac
}

tick_keys() {
    tick_esc=$(printf '\033') tick_cr=$(printf '\r') tick_eot=$(printf '\004')
    tick_at=1
    tick_seq=
    printf '%s\nArrow keys move, Space ticks, Enter accepts.\n' "$1" >/dev/tty
    while :; do
        tick_width=$(stty size </dev/tty 2>/dev/null | cut -d ' ' -f 2)
        [ "${tick_width:-0}" -gt 26 ] || tick_width=80
        tick_width=$((tick_width - 26))
        tick_rows >/dev/tty
        while :; do
            # The x keeps a new line, which $() would drop. Without a key, only the x comes back.
            tick_key=$(dd bs=1 count=1 </dev/tty 2>/dev/null && echo x) || fail "The terminal was closed."
            tick_key=${tick_key%x}
            tick_seq=${tick_key:+$tick_seq$tick_key}
            case $tick_seq in
                # Part of an arrow key. The rest follows.
                "$tick_esc"|"${tick_esc}["|"${tick_esc}O") continue ;;
                "${tick_esc}[A"|"${tick_esc}OA") tick_at=$((tick_at > 1 ? tick_at - 1 : tick_count)) ;;
                "${tick_esc}[B"|"${tick_esc}OB") tick_at=$((tick_at < tick_count ? tick_at + 1 : 1)) ;;
                ' ') tick_flip "$tick_at" ;;
                "$tick_cr"|'
') return 0 ;;
                "$tick_eot") fail "The terminal sent no more input." ;;
                *) tick_seq=; continue ;;
            esac
            tick_seq=
            break
        done
        # Up to the first row, then clear from there down.
        printf '\033[%sA\r\033[J' "$tick_count" >/dev/tty
    done
}

check_tick_numbers() {
    case $1 in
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
    printf 'Enter numbers from 1 to %s, separated by spaces, not: %s\n' "$tick_count" "$1"
}

# The same list for a terminal without single keys. Typed numbers tick and untick.
tick_numbers() {
    tick_at=0
    tick_width=200
    while :; do
        tick_rows
        ask "$1. Numbers to tick or untick. Enter accepts" '' check_tick_numbers
        [ -n "$answer" ] || return 0
        for tick_n in $answer; do tick_flip "$tick_n"; done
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
        printf 'Not an address or range: %s. Use one such as 192.168.1.5 or 192.168.1.0/24.\n' "$address"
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
        printf 'Not a port: %s. Use numbers from 1 to 65535, separated by commas, with /udp behind a number for UDP.\n' "${port:-nothing}"
        return 0
    done
}

check_time() {
    [ -z "$1" ] || printf '%s\n' "$1" | grep -Eq '^([01][0-9]|2[0-3]):[0-5][0-9]$' ||
        printf 'Not a time: %s. Use <hour>:<minute>, for example 03:30.\n' "$1"
}

check_version() {
    printf '%s\n' "$1" | grep -Eq '^(lts/(\*|[a-z]+)|node|v?[0-9]+(\.[0-9]+){0,2})$' ||
        printf 'Not a Node.js version: %s. Use a number such as 24, or lts/* for the newest long-term version.\n' "$1"
}

home_of() {
    getent passwd "$1" | cut -d: -f6
}

# Lists the users that people log in with.
login_users() {
    getent passwd | awk -F: '$3 >= 1000 && $3 < 60000 { print $1 }'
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

# The loader checks this last line, so a file that was cut off is never used.
# <--Febkosq8 questions.sh - end-->
