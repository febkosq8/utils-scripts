#!/bin/sh
# Creates a sudo user and gives it SSH keys. An existing user is kept and updated.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/create-user.sh | sudo sh -s -- --user NAME [--copy-keys-from USER] [--github-keys NAME_OR_URL] [--add-keys] [--passwordless-sudo] [--defaults] [--verbose] [--state-dir DIR]
set -eu

version='1.1.0'
title='User setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Creates a sudo user and gives it SSH keys. An existing user is kept and updated.'
usage='create-user.sh --user NAME [--copy-keys-from USER] [--github-keys NAME_OR_URL] [--add-keys] [--passwordless-sudo] [--defaults] [--verbose] [--state-dir DIR] [--help]'

add_keys_url='https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/ssh/add-keys.sh'

# Lines look like [HH:MM:SS] [LEVEL] [script] message. ERROR goes to stderr. DEBUG shows only with --verbose.
# Everything a run prints is also copied to a state file, for debugging: /var/log/febkosq8-utils-scripts
# as root, or ~/.local/state/febkosq8-utils-scripts otherwise. The last 10 runs of each script are kept.
state_script='create-user'
state_file=
state_t0=$(date +%s)
verbose=0

say() {
    printf '[%s] [%s] [%s] %s\n' "$(date +%H:%M:%S)" "$1" "$state_script" "$2"
}

log() {
    say INFO "$*"
}

success() {
    say SUCCESS "$*"
}

warn() {
    say WARN "$*"
}

debug() {
    if [ "$verbose" -eq 1 ]; then
        say DEBUG "$*"
    elif [ -n "$state_file" ]; then
        say DEBUG "$*" >>"$state_file"
    fi
}

fail() {
    say ERROR "$*" >&2
    exit 1
}

# Usage: took START. Prints the time since START (from date +%s), such as 1m 12s.
took() {
    took_s=$(($(date +%s) - $1))
    if [ "$took_s" -ge 60 ]; then printf '%sm %ss' $((took_s / 60)) $((took_s % 60)); else printf '%ss' "$took_s"; fi
}

# Prints a time stamp such as 25-Dec-2026_01-15-30, with the month always in English.
state_stamp() {
    LC_ALL=C date +%d-%b-%Y_%H-%M-%S
}

# Usage: state_start "$@". Answers --help, reads --state-dir, starts the state file and prints the title.
state_start() {
    state_given_dir=
    state_prev=
    for state_arg in "$@"; do
        if [ "$state_prev" = --state-dir ]; then
            state_given_dir=$state_arg
            case $state_arg in ''|-*) fail "--state-dir needs a folder." ;; esac
        elif [ "$state_arg" = -h ] || [ "$state_arg" = --help ]; then
            state_info
            printf '\nUsage: %s\n' "$usage"
            exit 0
        fi
        state_prev=$state_arg
    done
    [ "$state_prev" != --state-dir ] || fail "--state-dir needs a folder."
    state_copying=0
    state_open "$@"
    state_info
    printf '%-10s : %s\n' 'State file' "${state_file:-none}"
    state_flush
}

# Prints the name, title, description, version and repository of this script.
state_info() {
    printf '%-10s : %s\n' Script "$state_script.sh" Title "$title" Desc "$desc" Version "$version" Repo "$repo"
}

# Creates an empty state file, $state_new, in $state_dir. If the name is taken, it tries the next second.
state_create() {
    # The umask makes a new folder 0700 and the file 0600. A folder that is already there keeps its mode.
    (umask 077 && mkdir -p "$state_dir") || return 1
    while :; do
        state_new=$state_dir/$state_script-$(state_stamp).log
        # set -C refuses a file that is already there, but still opens pipes and devices, so check for those too.
        if [ ! -e "$state_new" ] && [ ! -L "$state_new" ] && (umask 077 && set -C && : >"$state_new") 2>/dev/null; then
            # shellcheck disable=SC3067 # dash, bash and busybox all have -O.
            [ -f "$state_new" ] && [ ! -L "$state_new" ] && [ -O "$state_new" ]
            return
        fi
        [ -e "$state_new" ] || [ -L "$state_new" ] || return 1
        sleep 1
    done
}

# Starts the state file and copies everything the script prints into it.
state_open() {
    if [ -n "$state_given_dir" ]; then
        case $state_given_dir in /*) ;; *) state_given_dir=$PWD/$state_given_dir ;; esac
        state_dir=$state_given_dir
    elif [ "$(id -u)" -eq 0 ]; then
        state_dir=/var/log/febkosq8-utils-scripts
    else
        state_dir=${XDG_STATE_HOME:-$HOME/.local/state}/febkosq8-utils-scripts
    fi
    if ! state_create; then
        [ -z "$state_given_dir" ] || fail "Cannot write state files to $state_dir. Choose another folder with --state-dir DIR."
        return 0
    fi
    state_tmp=$(mktemp -d) && mkfifo "$state_tmp/out" "$state_tmp/err" || return 0
    state_file=$state_new
    printf '%s\n%s.sh %s\n%s\nArgs: %s\nHost: %s\nOS: %s\nUser: %s\nStart: %s\n\n' "$title" "$state_script" "$version" "$repo" "$*" \
        "$(uname -n)" "$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release 2>/dev/null | tr -d '"')" "$(id -un)" \
        "$(state_stamp)" >>"$state_file"
    # In a shared folder the old link and files can belong to another user. That must not stop the script.
    ln -sfn "${state_file##*/}" "$state_dir/$state_script-latest.log" 2>/dev/null || :
    # Newest first by file time, as the names do not sort by date.
    # shellcheck disable=SC2010,SC2012 # The names are this script's own, with no odd characters.
    ls -t "$state_dir" | grep -x "$state_script-[0-9]\{2\}-[A-Z][a-z]\{2\}-[0-9]\{4\}_[0-9]\{2\}-[0-9]\{2\}-[0-9]\{2\}\.log" | tail -n +11 |
        while IFS= read -r state_old; do rm -f "$state_dir/$state_old" 2>/dev/null || :; done
    state_copy
    trap state_end 0
    trap 'exit 1' HUP INT TERM
}

# Copies all output from now on to the state file, through the two pipes in $state_tmp.
state_copy() {
    # Two copies, so errors still reach the screen on stderr.
    (trap '' HUP INT TERM && exec tee -a "$state_file") <"$state_tmp/out" &
    state_tee_out=$!
    (trap '' HUP INT TERM && exec tee -a "$state_file" >&2) <"$state_tmp/err" &
    state_tee_err=$!
    exec 3>&1 4>&2 >"$state_tmp/out" 2>"$state_tmp/err"
    state_copying=1
    rm -rf "$state_tmp"
}

# Stops copying, once everything printed so far is on the screen and in the state file.
state_stop() {
    [ "$state_copying" -eq 1 ] || return 0
    state_copying=0
    exec 1>&3 2>&4 3>&- 4>&-
    wait "$state_tee_out" "$state_tee_err" || :
}

# Waits until everything printed so far is on the screen. Call it before anything that writes to /dev/tty,
# as that skips the pipes and would show up first.
state_flush() {
    [ "$state_copying" -eq 1 ] || return 0
    state_stop
    if state_tmp=$(mktemp -d) && mkfifo "$state_tmp/out" "$state_tmp/err"; then
        state_copy
    else
        warn "Cannot make a temporary folder. The rest of the output is not in the state file."
    fi
}

# Usage: state_end [EXIT_CODE]. Runs on exit: prints the run time and closes the state file.
state_end() {
    state_rc=${1:-$?}
    if [ "$state_rc" -eq 0 ]; then
        state_line=$(say SUCCESS "Finished in $(took "$state_t0").")
    else
        state_line=$(say ERROR "Failed after $(took "$state_t0"), exit code $state_rc.")
    fi
    if [ -n "$state_file" ]; then
        state_stop
        say INFO "State file: $state_file" | tee -a "$state_file"
        printf '%s\n\nExit code: %s\nEnd: %s\nRun time: %s\n' "$state_line" "$state_rc" \
            "$(state_stamp)" "$(took "$state_t0")" >>"$state_file"
    fi
    if [ "$state_rc" -eq 0 ]; then printf '%s\n' "$state_line"; else printf '%s\n' "$state_line" >&2; fi
}

home_of() {
    getent passwd "$1" | cut -d: -f6
}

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

# Usage: github_name VALUE. Prints the account name in a name or github.com address, or nothing if it is neither.
github_name() {
    LC_ALL=C
    name=$(printf '%s\n' "$1" | sed -E 's#^(https://)?(www\.)?github\.com/##; s#^@##; s#/$##; s#\.keys$##')
    case $name in ''|*[!A-Za-z0-9-]*|-*|*-|*--*) return 0 ;; esac
    [ "${#name}" -gt 39 ] || printf '%s\n' "$name"
}

check_github() {
    [ -z "$1" ] || [ -n "$(github_name "$1")" ] ||
        printf 'Not a GitHub account: %s. Use a name such as your-name, or its https://github.com address.\n' "$1"
}

# Usage: github_fetch NAME_OR_ADDRESS. Downloads the public SSH keys of an account and prints their fingerprints.
# The keys go into $github_keys and the name into $github. If it fails, both stay empty and $problem says why.
github_fetch() {
    github='' github_keys=''
    find_problem check_github "$1"
    [ -z "$problem" ] || return 0
    name=$(github_name "$1")
    if ! command -v curl >/dev/null 2>&1 || ! command -v ssh-keygen >/dev/null 2>&1; then
        problem="Reading keys from GitHub needs curl and ssh-keygen. Install them first."
        return 0
    fi
    github_dir=$(mktemp -d)
    log "Reading the SSH keys of github.com/$name."
    curl_rc=0
    # These keys can log in, so: https only, no redirects, no settings from a .curlrc, and limits on time and size.
    # Some curl versions only know the size up front, so ulimit also stops a file that keeps growing.
    code=$(ulimit -f 256; curl -q -s --proto '=https' --connect-timeout 10 --max-time 20 --max-filesize 65536 \
        -o "$github_dir/answer" -w '%{http_code}' "https://github.com/$name.keys" 2>/dev/null) || curl_rc=$?
    case $curl_rc:$code in
        0:200) github_read ;;
        0:404) problem="GitHub has no account called $name." ;;
        0:429|0:5??) problem="GitHub is busy or limits requests right now (HTTP $code). Try again later." ;;
        0:*) problem="GitHub gave an answer that is not keys (HTTP $code)." ;;
        6:*) problem="Could not find github.com. Check the network and DNS." ;;
        7:*) problem="Could not connect to github.com. Check the network." ;;
        28:*) problem="GitHub did not answer in time. Try again later." ;;
        63:*|153:*) problem="GitHub sent too much to be a list of keys." ;;
        *) problem="Could not read from github.com (curl error $curl_rc)." ;;
    esac
    rm -rf "$github_dir"
}

# Keeps only plain public keys from the answer, without options or comments.
github_read() {
    : >"$github_dir/keys"
    github_bad=0
    github_prints=
    while read -r type key _ || [ -n "$type" ]; do
        case $type in
            '') continue ;;
            ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com) ;;
            *) key= ;;
        esac
        case $key in ''|*[!A-Za-z0-9+/=]*) github_bad=$((github_bad + 1)); continue ;; esac
        printf '%s %s github.com/%s\n' "$type" "$key" "$name" >"$github_dir/key"
        if ! print=$(ssh-keygen -l -f "$github_dir/key" 2>/dev/null </dev/null); then
            github_bad=$((github_bad + 1))
        elif ! grep -Fxq -f "$github_dir/key" "$github_dir/keys"; then
            cat "$github_dir/key" >>"$github_dir/keys"
            github_prints="$github_prints$(printf '%s\n' "$print" | awk '{ printf "  %-22s %s", type, $2 }' type="$type")
"
        fi
    done <"$github_dir/answer"
    if [ ! -s "$github_dir/keys" ]; then
        problem="GitHub gave an answer that is not keys."
        [ "$github_bad" -gt 0 ] || problem="$name has no SSH keys on GitHub."
        return 0
    fi
    github=$name
    github_keys=$(cat "$github_dir/keys")
    github_count=$(wc -l <"$github_dir/keys" | tr -d ' ')
    [ "$github_bad" -eq 0 ] || warn "Left out $github_bad lines from GitHub that are not SSH keys."
    log "SSH keys of github.com/$name. Whoever holds one of them can log in:"
    printf '%s' "$github_prints"
}

# Asks for an account until its keys are read and agreed to. An empty answer leaves $github empty.
ask_github() {
    while :; do
        github='' github_keys=''
        ask "GitHub name or address. Leave empty for none" '' check_github
        [ -n "$answer" ] || return 0
        github_fetch "$answer"
        if [ -n "$problem" ]; then
            say ERROR "$problem" >&2
            continue
        fi
        if [ "$github_count" -eq 1 ]; then ask_yes "Add this key?" n; else ask_yes "Add these $github_count keys?" n; fi
        [ "$answer" -eq 0 ] || return 0
    done
}

# Lists the users who have an SSH key.
key_users() {
    getent passwd | while IFS=: read -r name _ _ _ _ home _; do
        ! grep -Eq '^[^#]*(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' "$home/.ssh/authorized_keys" 2>/dev/null || printf '%s\n' "$name"
    done
}

check_user() {
    if [ -z "$1" ]; then
        echo "Give the user to create, such as alex. The option is --user NAME."
    elif [ "$1" = root ]; then
        echo "Choose a user other than root."
    elif ! printf '%s\n' "$1" | grep -Eq '^[a-z_][a-z0-9_-]{0,31}$'; then
        printf 'Not a valid user name: %s. Use up to 32 lowercase letters, digits, - and _, starting with a letter.\n' "$1"
    fi
}

check_copy_from() {
    if ! id "$1" >/dev/null 2>&1; then
        printf 'User %s does not exist.\n' "$1"
    elif [ ! -s "$(home_of "$1")/.ssh/authorized_keys" ]; then
        printf '%s is missing or empty.\n' "$(home_of "$1")/.ssh/authorized_keys"
    fi
}

# For a list where every answer is fine.
check_anything() {
    :
}

# Usage: github_block FILE. Puts the GitHub keys into a marked block in FILE, in place of the one from an earlier run.
# A key that is already on one of your own lines stays there and is left out of the block.
github_block() {
    begin='# <--Febkosq8 GitHub keys - start-->'
    end='# <--Febkosq8 GitHub keys - end-->'
    # Without a matching end line, removing the old block could remove your own keys.
    awk -v begin="$begin" -v end="$end" '
        $0 == begin { if (inside) exit bad = 1; inside = 1 }
        $0 == end { if (!inside) exit bad = 1; inside = 0 }
        END { exit bad || inside }
    ' "$1" || fail "The \"$begin\" and \"$end\" lines in $keys_file do not match up. Fix them by hand first."
    awk -v begin="$begin" -v end="$end" '
        $0 == begin { inside = 1 }
        !inside && !/^[[:space:]]*#/ { print }
        $0 == end { inside = 0 }
    ' "$1" >"$work_dir/own"
    printf '%s\n' "$github_keys" | while read -r type key comment; do
        grep -Fq -e "$type $key" "$work_dir/own" || printf '%s %s %s\n' "$type" "$key" "$comment"
    done >"$work_dir/block"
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

main() {
    state_start "$@"
    defaults=0
    user=
    copy_from=
    github_from=
    github=
    github_keys=
    add_keys=
    passwordless=
    while [ $# -gt 0 ]; do
        case $1 in
            --user) [ $# -ge 2 ] || fail "--user needs a value."; user=$2; shift 2 ;;
            --copy-keys-from) [ $# -ge 2 ] || fail "--copy-keys-from needs a value."; copy_from=$2; shift 2 ;;
            --github-keys) [ $# -ge 2 ] || fail "--github-keys needs a value."; github_from=$2; shift 2 ;;
            --add-keys) add_keys=1; shift ;;
            --passwordless-sudo) passwordless=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            *) fail "Unknown option: $1. Usage: $usage" ;;
        esac
    done

    [ "$(id -u)" -eq 0 ] || fail "Run this script as root (use sudo)."
    check_given check_user "$user"
    check_given check_copy_from "$copy_from"
    for tool in useradd visudo runuser; do
        command -v "$tool" >/dev/null 2>&1 || fail "$tool is missing. Run base-system.sh first."
    done
    if [ -n "$github_from" ]; then
        github_fetch "$github_from"
        [ -z "$problem" ] || fail "$problem"
    fi

    [ -n "$user" ] || { ask "User to create or update" '' check_user; user=$answer; }

    # Where the user's SSH keys come from, without what an option already set.
    with_keys=$(key_users)
    sources=
    [ -n "$copy_from" ] || [ -z "$with_keys" ] || sources="user Copy them from another user on this system
"
    [ -n "$github" ] || sources="${sources}github Take them from a GitHub profile
"
    [ -n "$add_keys" ] || sources="${sources}febkosq8 Febkosq8's own keys, for Febkosq8's servers
"
    add_keys=${add_keys:-0}
    if [ -n "$sources" ]; then
        tick "SSH keys that can log in as $user" '' "${sources%?}" check_anything
        for source in $answer; do
            case $source in
                user) choose "Copy the SSH keys of" '' "$with_keys"; copy_from=$answer ;;
                github) ask_github ;;
                febkosq8) add_keys=1 ;;
            esac
        done
    fi
    [ -n "$passwordless" ] || { ask_yes "Let $user use sudo without a password?" n; passwordless=$answer; }

    debug "User: $user. Copy keys from: ${copy_from:-none}. GitHub: ${github:-none}. Add keys: $add_keys. Passwordless sudo: $passwordless."

    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0

    if [ "$add_keys" -eq 1 ]; then
        curl -fsSL "$add_keys_url" -o "$work_dir/add-keys.sh" || fail "Could not download add-keys.sh."
    fi

    if id "$user" >/dev/null 2>&1; then
        log "User $user already exists."
    else
        useradd --create-home --shell /bin/bash "$user"
        success "User $user created."
    fi

    # Lets the user read system logs, which the login summary needs.
    ! getent group systemd-journal >/dev/null || usermod -aG systemd-journal "$user"

    user_home=$(home_of "$user")
    user_group=$(id -gn "$user")

    if [ -n "$copy_from$github" ]; then
        keys_file="$user_home/.ssh/authorized_keys"
        install -d -m 700 -o "$user" -g "$user_group" "$user_home/.ssh"
        : > "$work_dir/old"
        [ ! -f "$keys_file" ] || cat "$keys_file" > "$work_dir/old"
        source_keys=
        [ -z "$copy_from" ] || source_keys="$(home_of "$copy_from")/.ssh/authorized_keys"
        # The lines that are there stay as they are. From the other user come only keys that are new here.
        awk 'own { print; seen[$0] = 1; next } NF && !/^[[:space:]]*#/ && !seen[$0]++' \
            own=1 "$work_dir/old" own=0 "${source_keys:-/dev/null}" > "$work_dir/keys"
        [ -z "$github" ] || github_block "$work_dir/keys"
        install -m 600 -o "$user" -g "$user_group" "$work_dir/keys" "$keys_file"
        debug "Wrote $keys_file."
        [ -z "$copy_from" ] || success "SSH keys copied from $copy_from."
        [ -z "$github" ] || success "SSH keys of github.com/$github are in place."
    fi

    if [ "$add_keys" -eq 1 ]; then
        cd /
        runuser -u "$user" -- env HOME="$user_home" sh < "$work_dir/add-keys.sh"
    fi

    # The admin group has a different name on each Linux system, so give the user a rule of their own.
    if [ "$passwordless" -eq 1 ]; then
        printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "$user" > "$work_dir/sudoers"
    else
        printf '%s ALL=(ALL:ALL) ALL\n' "$user" > "$work_dir/sudoers"
    fi
    visudo -cf "$work_dir/sudoers" >/dev/null || fail "The sudo rule is not valid. Nothing was changed for sudo."
    install -m 440 -o root -g root "$work_dir/sudoers" "/etc/sudoers.d/90-$user"
    debug "Wrote /etc/sudoers.d/90-$user."

    if [ "$passwordless" -eq 1 ]; then
        success "User $user can use sudo without a password."
    elif passwd -S "$user" | awk '{ exit $2 ~ /^PS?$/ }'; then
        # sudo asks for a password, and this user does not have one yet.
        if can_ask; then
            warn "Choose a password for $user. It is needed for sudo."
            state_flush
            passwd "$user" </dev/tty
        else
            warn "User $user has no password, so sudo will not work yet. Run: sudo passwd $user"
        fi
    fi

    if [ ! -s "$user_home/.ssh/authorized_keys" ]; then
        warn "User $user has no SSH keys yet. Add them before you run harden-ssh.sh."
    fi
    warn "Log in as $user from a new terminal before you remove any other user."
}

main "$@"
