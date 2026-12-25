#!/bin/sh
# Creates an Ubuntu container on a Proxmox host and runs the Linux setup scripts inside it.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/proxmox/ubuntu-container.sh | sh -s -- --user NAME [options] [--defaults] [--verbose] [--state-dir DIR]
# Run it as root on the Proxmox host. Every option is listed in the README next to this script.
set -eu

version='1.1.0'
title='Proxmox Ubuntu container setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Creates an Ubuntu container on a Proxmox host and runs the Linux setup scripts inside it.'
usage='ubuntu-container.sh --user NAME [--id ID] [--hostname NAME] [--ubuntu VERSION]
  [--template-storage NAME] [--storage NAME] [--disk GB] [--cores N] [--memory MB] [--swap MB]
  [--bridge NAME] [--vlan TAG] [--ip dhcp|ADDRESS/BITS] [--gateway ADDRESS] [--privileged] [--start-on-boot|--no-start-on-boot]
  [--ssh-key-file FILE] [--github-keys NAME_OR_URL] [--add-keys] [--passwordless-sudo] [--timezone AREA/CITY] [--ssh-port PORT]
  [--skip STEP] [--tailscale] [--docker] [--node] [--pnpm] [--pm2] [--cloudflared] [--latest-git] [--zsh]
  [--git-name NAME] [--git-email EMAIL] [--defaults] [--verbose] [--state-dir DIR] [--help]'

base_url='https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup'
skippable='harden-ssh firewall fail2ban shell-profile login-messages quiet-messages auto-updates'
temp_sudo=/etc/sudoers.d/99-ubuntu-container-setup
# Where the scripts run as root inside the container keep their state files.
root_state=/var/log/febkosq8-utils-scripts

# Lines look like [HH:MM:SS] [LEVEL] [script] message. ERROR goes to stderr. DEBUG shows only with --verbose.
# Everything a run prints is also copied to a state file, for debugging: /var/log/febkosq8-utils-scripts
# as root, or ~/.local/state/febkosq8-utils-scripts otherwise. The last 10 runs of each script are kept.
state_script='ubuntu-container'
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

usage() {
    printf 'Usage: %s\n' "$usage"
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

# For a list where every answer is fine.
check_anything() {
    :
}

# Usage: in_range NUMBER MIN MAX.
in_range() {
    case $1 in ''|0?*|*[!0-9]*|??????????*) return 1 ;; esac
    [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}

# Usage: in_list LIST VALUE. LIST has one entry per line.
in_list() {
    printf '%s\n' "$1" | grep -Fxq -e "$2"
}

# Usage: one_line LIST. Prints the entries on one line, separated by spaces.
one_line() {
    printf '%s\n' "$1" | paste -sd ' ' -
}

# Four numbers from 0 to 255 with no zero in front, as in RFC 3986, section 3.2.2.
is_ipv4() {
    printf '%s\n' "$1" | grep -Eq '^((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])$'
}

# The checks. Each one prints what is wrong with the value, or nothing.
check_id() {
    if ! in_range "$1" 100 999999999; then
        printf 'Not a valid container ID: %s. Use a number from 100 to 999999999.\n' "$1"
    elif ! pvesh get /cluster/nextid --vmid "$1" >/dev/null 2>&1; then
        printf 'ID %s is already in use. Choose another.\n' "$1"
    fi
}

check_hostname() {
    printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$' ||
        printf 'Not a valid host name: %s. Use up to 63 letters, digits and hyphens.\n' "$1"
}

check_ubuntu() {
    in_list "$versions" "$1" || printf 'No template for Ubuntu %s. Choose one of: %s\n' "$1" "$(one_line "$versions")"
}

check_template_storage() {
    in_list "$template_storages" "$1" ||
        printf 'Storage %s cannot hold templates. Choose one of: %s\n' "$1" "$(one_line "$template_storages")"
}

check_storage() {
    in_list "$disk_storages" "$1" ||
        printf 'Storage %s cannot hold container disks. Choose one of: %s\n' "$1" "$(one_line "$disk_storages")"
}

check_disk() {
    in_range "$1" 1 999999 || printf 'Not a disk size: %s. Use a whole number of GB, from 1.\n' "$1"
}

# Proxmox itself sets the limits for cores and memory.
check_cores() {
    in_range "$1" 1 8192 || printf 'Not a number of cores: %s. Use a whole number from 1 to 8192.\n' "$1"
}

check_memory() {
    in_range "$1" 16 999999999 || printf 'Not a memory size: %s. Use a whole number of MB, from 16.\n' "$1"
}

check_swap() {
    in_range "$1" 0 999999999 || printf 'Not a swap size: %s. Use a whole number of MB, or 0 for none.\n' "$1"
}

check_bridge() {
    in_list "$bridges" "$1" || printf 'There is no network bridge called %s. Choose one of: %s\n' "$1" "$(one_line "$bridges")"
}

check_vlan() {
    [ -z "$1" ] || in_range "$1" 1 4094 || printf 'Not a VLAN tag: %s. Use a number from 1 to 4094, or leave it empty.\n' "$1"
}

check_ip() {
    if [ "$1" = dhcp ]; then
        [ -z "$gateway" ] || echo "A gateway needs a fixed address, such as 192.168.1.50/24, not dhcp."
    elif ! is_ipv4 "${1%/*}" || ! in_range "${1##*/}" 1 32; then
        printf 'Not a valid address: %s. Use ADDRESS/BITS, such as 192.168.1.50/24, or dhcp.\n' "$1"
    fi
}

check_gateway() {
    if [ -z "$1" ]; then
        echo "A fixed address needs a gateway, such as 192.168.1.1. The option is --gateway ADDRESS."
    elif ! is_ipv4 "$1"; then
        printf 'Not a valid gateway: %s. Use an address such as 192.168.1.1.\n' "$1"
    elif [ "$1" = "${ip%/*}" ]; then
        echo "The gateway cannot be the address of the container itself."
    fi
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

# Usage: check_skip STEPS.
check_skip() {
    set -f
    for step in $1; do
        case " $skippable " in
            *" $step "*) ;;
            *) printf 'Cannot skip %s. Steps you can skip: %s\n' "$step" "$skippable"; return 0 ;;
        esac
    done
    case "$zsh $1 " in "1 "*" shell-profile "*) echo "zsh needs the shell-profile step." ;; esac
}

# Usage: check_steps STEPS. The steps to run, as ticked in the list.
check_steps() {
    [ "$zsh" != 1 ] || case " $1 " in *" shell-profile "*) ;; *) echo "zsh needs the shell-profile step." ;; esac
}

check_key_file() {
    if [ -z "$1" ]; then
        :
    elif [ ! -f "$1" ]; then
        printf '%s does not exist. Give the full path of a file on this host.\n' "$1"
    elif ! grep -Eq '^[^#]*(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' "$1"; then
        printf '%s has no SSH public keys.\n' "$1"
    fi
}

# Usage: check_sources SOURCES. harden-ssh would lock out a user without a key.
check_sources() {
    skipped harden-ssh || [ -n "$1$key_file$github" ] || [ "$add_keys" = 1 ] ||
        printf 'harden-ssh turns off password logins, so %s needs an SSH key. Choose where it comes from. The options are --ssh-key-file FILE, --github-keys NAME and --add-keys, or --skip harden-ssh.\n' "$user"
}

check_timezone() {
    [ -z "$1" ] || timedatectl list-timezones | grep -Fxq -e "$1" ||
        printf 'Not a time zone: %s. Use one such as Europe/London. List them with: timedatectl list-timezones\n' "$1"
}

check_ssh_port() {
    in_range "$1" 1 65535 || printf 'Not a valid SSH port: %s. Use a number from 1 to 65535.\n' "$1"
}

check_git_name() {
    [ -n "$1" ] || [ -z "$git_email" ] || echo "Git needs a name too. The option is --git-name NAME."
}

check_git_email() {
    if [ -z "$1" ]; then
        echo "Git needs an email too. The option is --git-email EMAIL."
    elif ! printf '%s\n' "$1" | grep -Eq '^[^@[:space:]]+@[^@[:space:]]+$'; then
        printf 'Not an email address: %s. Use one such as you@example.com.\n' "$1"
    fi
}

# Lists the network bridges of this host, without the ones Proxmox makes for its firewall.
bridges_list() {
    {
        ip -o link show type bridge | awk -F': ' '{ sub(/@.*/, "", $2); print $2 }'
        ! command -v ovs-vsctl >/dev/null 2>&1 || ovs-vsctl list-br
    } | grep -v '^fwbr' | sort -u || true
}

# Usage: storages CONTENT. Lists the active storages that can hold this content.
storages() {
    pvesm status --content "$1" 2>/dev/null | awk 'NR > 1 && $3 == "active" { print $1 }'
}

# Usage: pick_default LIST PREFERRED. Prints PREFERRED if it is in LIST, or else the first entry.
pick_default() {
    if printf '%s\n' "$1" | grep -Fxq "$2"; then printf '%s\n' "$2"; else printf '%s\n' "$1" | head -n 1; fi
}

skipped() {
    case " $skip " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

# Usage: in_container COMMAND... Runs a command as root inside the container.
in_container() {
    # pct passes on this host's language settings, which a new container lacks. C.UTF-8 is always there.
    # It passes on the umask too. With 077, users in the container could not read the settings files the steps write.
    (umask 022 && pct exec "$id" -- env -u LC_ALL -u LANGUAGE LANG=C.UTF-8 "$@" </dev/null)
}

# Usage: step_failed DIR. DIR is the folder in the container where the step keeps its state file.
step_failed() {
    step_error="$step failed after $(took "$step_t0")."
    # A step that failed before it started, such as in the download, has no state file.
    if in_container test -e "$1/$step-latest.log"; then
        step_error="$step_error Its state file in the container: $1/$step-latest.log."
    else
        step_error="$step_error It left no state file in the container."
    fi
    fail "$step_error The container is still there. Fix the problem and run the script inside it, or remove the container with: pct destroy $id"
}

# Usage: root_step SCRIPT ARGS... Downloads a setup script inside the container and runs it as root.
root_step() {
    log "Running $1."
    script=$1
    step=${script##*/}
    step=${step%.sh}
    step_t0=$(date +%s)
    shift
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    [ -z "$state_given_dir" ] || set -- "$@" --state-dir "$state_given_dir"
    # shellcheck disable=SC2016 # The container's shell expands these.
    in_container sh -c 'f=$(mktemp) || exit 1
curl -fsSL "$1" -o "$f" || { rm -f "$f"; echo "Could not download $1" >&2; exit 1; }
shift; sh "$f" "$@"; rc=$?; rm -f "$f"; exit $rc' sh "$base_url/$script" "$@" ||
        step_failed "${state_given_dir:-$root_state}"
    success "$step finished in $(took "$step_t0")."
    steps_done="$steps_done $step"
}

# Usage: user_step SCRIPT ARGS... Runs a setup script inside the container as the new user.
user_step() {
    log "Running $1 as $user."
    script=$1
    step=${script##*/}
    step=${step%.sh}
    step_t0=$(date +%s)
    shift
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    # No --state-dir here, as root owns that folder. The user's steps use the user's default folder.
    user_state=$user_home/.local/state/febkosq8-utils-scripts
    # The step may call sudo with no one there to type a password, so allow it until the step ends.
    if [ "$passwordless" -eq 0 ]; then
        temp_sudo_added=1
        # shellcheck disable=SC2016 # The container's shell expands these.
        in_container sh -c 'printf "%s ALL=(ALL:ALL) NOPASSWD: ALL\n" "$1" > "$2" && chmod 440 "$2"' sh "$user" "$temp_sudo" ||
            fail "Could not let $user use sudo for $step."
    fi
    # shellcheck disable=SC2016 # The container's shell expands these.
    in_container runuser -u "$user" -- env HOME="$user_home" USER="$user" LOGNAME="$user" SHELL=/bin/bash XDG_STATE_HOME="$user_home/.local/state" sh -c 'cd "$HOME" || exit 1
f=$(mktemp) || exit 1
curl -fsSL "$1" -o "$f" || { rm -f "$f"; echo "Could not download $1" >&2; exit 1; }
shift; sh "$f" "$@"; rc=$?; rm -f "$f"; exit $rc' sh "$base_url/$script" "$@" ||
        step_failed "$user_state"
    cleanup
    success "$step finished in $(took "$step_t0")."
    steps_done="$steps_done $step"
}

# Usage: shell_quote VALUE. Prints VALUE so that a shell reads it back as one word.
shell_quote() {
    case $1 in
        ''|*[!A-Za-z0-9_./:@%+,=-]*) printf '%s\n' "$1" | sed "s/'/'\\\\''/g; 1s/^/'/; \$s/\$/'/" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

# Prints the README's command with every setting this run used, except the ID and a random host name.
rerun_command() {
    # --defaults answers no to what is off here, as most of those options have no "off" form.
    set -- --defaults --user "$user"
    [ "$hostname" = "$default_hostname" ] || set -- "$@" --hostname "$hostname"
    set -- "$@" --ubuntu "$ubuntu" --template-storage "$template_storage" --storage "$storage" --disk "$disk" \
        --cores "$cores" --memory "$memory" --swap "$swap" --bridge "$bridge" ${vlan:+--vlan "$vlan"} \
        --ip "$ip" ${gateway:+--gateway "$gateway"}
    [ "$privileged" -eq 0 ] || set -- "$@" --privileged
    if [ "$onboot" -eq 1 ]; then set -- "$@" --start-on-boot; else set -- "$@" --no-start-on-boot; fi
    case $key_file in
        '') ;;
        /*) set -- "$@" --ssh-key-file "$key_file" ;;
        *) set -- "$@" --ssh-key-file "$PWD/$key_file" ;;
    esac
    set -- "$@" ${github:+--github-keys "$github"}
    [ "$add_keys" -eq 0 ] || set -- "$@" --add-keys
    [ "$passwordless" -eq 0 ] || set -- "$@" --passwordless-sudo
    set -- "$@" ${timezone:+--timezone "$timezone"} ${ssh_port:+--ssh-port "$ssh_port"}
    for value in $skip; do set -- "$@" --skip "$value"; done
    [ "$tailscale" -eq 0 ] || set -- "$@" --tailscale
    [ "$docker" -eq 0 ] || set -- "$@" --docker
    [ "$node" -eq 0 ] || set -- "$@" --node
    [ "$pnpm" -eq 0 ] || set -- "$@" --pnpm
    [ "$pm2" -eq 0 ] || set -- "$@" --pm2
    [ "$cloudflared" -eq 0 ] || set -- "$@" --cloudflared
    [ "$latest_git" -eq 0 ] || set -- "$@" --latest-git
    [ "$zsh" -eq 0 ] || set -- "$@" --zsh
    [ -z "$git_name" ] || set -- "$@" --git-name "$git_name" --git-email "$git_email"
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    [ -z "$state_given_dir" ] || set -- "$@" --state-dir "$state_given_dir"
    # The Notes box fits about 68 characters, and one longer line makes the whole note wider than the box.
    # So the address is split too. Its next lines start at the left edge, as a space there would break it.
    printf 'curl -fsSL %s/\\\n%s/\\\nproxmox/ubuntu-container.sh | sh -s --' \
        "${base_url%%/febkosq8/*}" "febkosq8/${base_url#*/febkosq8/}"
    # An option goes on a new line when the line has 40 characters or more. The first option always does.
    note_width=40
    for value in "$@"; do
        value=$(shell_quote "$value")
        case $value in
            --*) [ "$note_width" -lt 40 ] || { printf ' \\\n '; note_width=0; } ;;
        esac
        printf ' %s' "$value"
        note_width=$((note_width + ${#value} + 1))
    done
    printf '\n'
}

# Usage: note_html VALUE. Prints VALUE safe for HTML, and lets a long path wrap after a slash.
note_html() {
    printf '%s\n' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s|/|/<wbr>|g'
}

# Usage: note_list ' A B'. Prints "A, B", or "none".
note_list() {
    printf '%s\n' "$1" | sed 's/^ *//; s/ *$//; s/  */, /g; s/^$/none/'
}

# Usage: note_row NAME HTML. Prints one table row.
note_row() {
    printf '<tr><td width="125">%s</td><td>%s</td></tr>\n' "$1" "$2"
}

# Usage: note_fold TITLE. Prints what it reads as a folded part, with a line below it.
note_fold() {
    printf '\n<details><summary><b>%s</b></summary>\n\n' "$1"
    cat
    # The empty paragraphs give the same gap above and below the line.
    printf '\n</details>\n\n<p></p><hr><p></p>\n'
}

# Usage: note_text running|finished|stopped. Prints the container's note, in Markdown and HTML.
# Proxmox removes inline styles, but keeps tables, folds and the classes of its own icons and colors.
note_text() {
    case $1 in
        running) note_icon='fa-clock-o warning' note_result='Setup is running' ;;
        finished) note_icon='fa-check-circle good' note_result='Setup finished' ;;
        stopped) note_icon='fa-times-circle critical' note_result="Setup stopped at $step" ;;
    esac
    # harden-ssh sets the port, so without it SSH stays on 22.
    note_port=22
    skipped harden-ssh || note_port=$ssh_port
    note_ssh="<code>ssh -p $note_port $user@$address</code>"
    if [ "$1" = running ] || [ -z "$address" ]; then
        note_ssh='not ready yet'
    elif [ "$1" = stopped ]; then
        note_ssh="$note_ssh (may not work yet)"
    elif [ "$ip" = dhcp ]; then
        note_ssh="$note_ssh (from DHCP, can change)"
    fi

    printf '<h4><i class="fa %s"></i> %s</h4>\n\n<table width="100%%">\n' "$note_icon" "$note_result"
    note_row SSH "$note_ssh"
    note_row 'Shell from the host' "<code>pct enter $id</code>"
    note_row Container "$hostname, Ubuntu $ubuntu, user $user"
    printf '</table>\n\n<p></p>\n'
    {
        printf '<table width="100%%">\n'
        note_row 'Time zone' "$(note_html "${timezone:-unchanged}")"
        note_row Sudo "$( [ "$passwordless" -eq 1 ] && echo 'no password needed' || echo 'asks for a password')"
        note_row Privileged "$( [ "$privileged" -eq 1 ] && echo yes || echo no)"
        note_row 'Steps done' "$(note_list "$steps_done")"
        note_row 'Steps skipped' "$(note_list "$skip")"
        note_row Extras "$(note_list "$extras")"
        printf '</table>\n'
    } | note_fold 'What was set up'
    # shellcheck disable=SC2016 # The backticks are Markdown.
    printf '```sh\n%s\n```\n' "$(rerun_command)" | note_fold 'Make another one like it'
    {
        printf '<table width="100%%">\n'
        note_row 'On the host' "<samp>$(note_html "${state_file:-none}")</samp>"
        note_row 'In the container' "<samp>$(note_html "${state_given_dir:-$root_state}")</samp>${user_state:+<br><samp>$(note_html "$user_state")</samp>}"
        printf '</table>\n'
    } | note_fold 'Log files'
    # A div has no gap below it, so the closed note fits the box without scrolling.
    printf '\n<div>Made %s by <a href="%s">%s.sh</a> %s</div>\n' "$made" "$repo" "$state_script" "$version"
}

# Usage: write_note running|finished|stopped. Sets the note of the new container. A note that fails never stops the setup.
write_note() {
    # Proxmox allows 8192 characters and keeps the line breaks.
    pct set "$id" --description "$(note_text "$1")" ||
        warn "Could not write the note of container $id."
}

# Removes the temporary sudo rule. If that fails, the next call tries again. The last one is on exit.
cleanup() {
    [ "$temp_sudo_added" -eq 1 ] || return 0
    if in_container rm -f "$temp_sudo"; then
        temp_sudo_added=0
    else
        warn "Could not remove $temp_sudo inside container $id. Remove it yourself."
    fi
}

main() {
    state_start "$@"
    defaults=0
    id='' hostname='' ubuntu='' template_storage='' storage='' disk='' cores='' memory='' swap=''
    bridge='' vlan='' ip='' gateway='' privileged='' onboot=''
    user='' key_file='' github_from='' github='' github_keys='' add_keys='' passwordless='' timezone='' ssh_port='' skip=''
    tailscale='' docker='' node='' pnpm='' pm2='' cloudflared='' latest_git='' zsh='' git_name='' git_email=''
    while [ $# -gt 0 ]; do
        case $1 in
            --id|--hostname|--ubuntu|--template-storage|--storage|--disk|--cores|--memory|--swap|--bridge|--vlan|--ip|--gateway|--ssh-key-file|--github-keys|--user|--timezone|--ssh-port|--skip|--git-name|--git-email)
                [ $# -ge 2 ] || fail "$1 needs a value."
                case $1 in
                    --id) id=$2 ;;
                    --hostname) hostname=$2 ;;
                    --ubuntu) ubuntu=$2 ;;
                    --template-storage) template_storage=$2 ;;
                    --storage) storage=$2 ;;
                    --disk) disk=$2 ;;
                    --cores) cores=$2 ;;
                    --memory) memory=$2 ;;
                    --swap) swap=$2 ;;
                    --bridge) bridge=$2 ;;
                    --vlan) vlan=$2 ;;
                    --ip) ip=$2 ;;
                    --gateway) gateway=$2 ;;
                    --ssh-key-file) key_file=$2 ;;
                    --github-keys) github_from=$2 ;;
                    --user) user=$2 ;;
                    --timezone) timezone=$2 ;;
                    --ssh-port) ssh_port=$2 ;;
                    --skip) skip="$skip $2" ;;
                    --git-name) git_name=$2 ;;
                    --git-email) git_email=$2 ;;
                esac
                shift 2 ;;
            --privileged) privileged=1; shift ;;
            --start-on-boot) onboot=1; shift ;;
            --no-start-on-boot) onboot=0; shift ;;
            --add-keys) add_keys=1; shift ;;
            --passwordless-sudo) passwordless=1; shift ;;
            --tailscale) tailscale=1; shift ;;
            --docker) docker=1; shift ;;
            --node) node=1; shift ;;
            --pnpm) pnpm=1; node=1; shift ;;
            --pm2) pm2=1; node=1; shift ;;
            --cloudflared) cloudflared=1; shift ;;
            --latest-git) latest_git=1; shift ;;
            --zsh) zsh=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            *) usage >&2; fail "Unknown option: $1" ;;
        esac
    done

    [ "$(id -u)" -eq 0 ] || fail "Run this script as root on the Proxmox host."
    for tool in pct pveam pvesm pvesh; do
        command -v "$tool" >/dev/null 2>&1 || fail "$tool is missing. Run this script on a Proxmox host."
    done

    log "Reading the Proxmox host."
    pveam update >/dev/null 2>&1 || warn "Could not update the template list. Using the list from before."
    available=$(pveam available --section system | awk '{ print $2 }' | grep -E '^ubuntu-[0-9]+\.[0-9]+-standard_' || true)
    [ -n "$available" ] || fail "Proxmox lists no Ubuntu templates. Check that this host can reach the internet."
    versions=$(printf '%s\n' "$available" | sed -E 's/^ubuntu-([0-9.]+)-.*/\1/' | sort -un)
    # The newest long-term version: an even year with .04.
    newest_lts=$(printf '%s\n' "$versions" | awk -F. '$1 % 2 == 0 && $2 == "04"' | tail -n 1)
    # A new random host name each run, such as ubuntu-k3f9.
    # Reads exactly 4 bytes: an endless tr </dev/urandom | head pipe can hang when SIGPIPE is ignored.
    default_hostname="ubuntu-$(od -An -N4 -tu1 /dev/urandom | awk '{ for (i = 1; i <= NF; i++) printf "%s", substr("abcdefghijklmnopqrstuvwxyz0123456789", $i % 36 + 1, 1) }')"
    template_storages=$(storages vztmpl)
    disk_storages=$(storages rootdir)
    [ -n "$template_storages" ] || fail "No active storage can hold container templates."
    [ -n "$disk_storages" ] || fail "No active storage can hold container disks."
    bridges=$(bridges_list)
    [ -n "$bridges" ] || fail "This host has no network bridge."
    host_timezone=$(timedatectl show --property=Timezone --value 2>/dev/null || true)

    # The options, before any question.
    check_given check_id "$id"
    check_given check_hostname "$hostname"
    check_given check_ubuntu "$ubuntu"
    check_given check_template_storage "$template_storage"
    check_given check_storage "$storage"
    check_given check_disk "$disk"
    check_given check_cores "$cores"
    check_given check_memory "$memory"
    check_given check_swap "$swap"
    check_given check_bridge "$bridge"
    check_given check_vlan "$vlan"
    check_given check_ip "$ip"
    check_given check_gateway "$gateway"
    check_given check_user "$user"
    check_given check_skip "${skip# }"
    check_given check_key_file "$key_file"
    check_given check_timezone "$timezone"
    check_given check_ssh_port "$ssh_port"
    check_given check_git_email "$git_email"
    if [ -n "$github_from" ]; then
        github_fetch "$github_from"
        [ -z "$problem" ] || fail "$problem"
    fi

    # Container questions.
    [ -n "$id" ] || { ask "Container ID" "$(pvesh get /cluster/nextid)" check_id; id=$answer; }
    [ -n "$hostname" ] || { ask "Host name" "$default_hostname" check_hostname; hostname=$answer; }
    [ -n "$ubuntu" ] || { choose "Ubuntu version" "$newest_lts" "$versions"; ubuntu=$answer; }
    [ -n "$template_storage" ] || { choose "Storage for the template" "$(pick_default "$template_storages" local)" "$template_storages"; template_storage=$answer; }
    [ -n "$storage" ] || { choose "Storage for the disk" "$(pick_default "$disk_storages" local-lvm)" "$disk_storages"; storage=$answer; }
    [ -n "$disk" ] || { ask "Disk size in GB" 8 check_disk; disk=$answer; }
    [ -n "$cores" ] || { ask "CPU cores" 2 check_cores; cores=$answer; }
    [ -n "$memory" ] || { ask "Memory in MB" 2048 check_memory; memory=$answer; }
    [ -n "$swap" ] || { ask "Swap in MB. 0 for none" 512 check_swap; swap=$answer; }
    [ -n "$bridge" ] || { choose "Network bridge" "$(pick_default "$bridges" vmbr0)" "$bridges"; bridge=$answer; }
    [ -n "$vlan" ] || { ask "VLAN tag. Leave empty for none" '' check_vlan; vlan=$answer; }
    [ -n "$ip" ] || { ask "IP address as ADDRESS/BITS, or dhcp" dhcp check_ip; ip=$answer; }
    [ "$ip" = dhcp ] || [ -n "$gateway" ] || { ask "Gateway address" '' check_gateway; gateway=$answer; }
    [ -n "$privileged" ] || { ask_yes "Make it a privileged container? Root inside is then root on this host" n; privileged=$answer; }
    [ -n "$onboot" ] || { ask_yes "Start it when Proxmox starts?" y; onboot=$answer; }

    # Setup questions. The steps come first, as the SSH keys, the SSH port and zsh depend on them.
    [ -n "$user" ] || { ask "User to create inside the container" '' check_user; user=$answer; }
    steps='' entries=''
    for step in $skippable; do
        ! skipped "$step" || continue
        steps="$steps $step"
        case $step in
            harden-ssh) text="Own SSH port, key logins only" ;;
            firewall) text="Blocks everything except SSH" ;;
            fail2ban) text="Bans repeated failed logins" ;;
            shell-profile) text="Bash settings" ;;
            login-messages) text="Warning banner and system summary" ;;
            quiet-messages) text="Hides the welcome text and apt news" ;;
            auto-updates) text="Installs updates every day" ;;
        esac
        entries="$entries$step $text
"
    done
    if [ -n "$entries" ]; then
        tick "Steps to run. Untick the ones to skip" "${steps# }" "${entries%?}" check_steps
        for step in $steps; do
            case " $answer " in *" $step "*) ;; *) skip="$skip $step" ;; esac
        done
    fi

    # Where the SSH keys come from, without what an option already set.
    entries=
    [ -n "$key_file" ] || entries="file A file with public keys on this host
"
    [ -n "$github" ] || entries="${entries}github A GitHub profile
"
    [ -n "$add_keys" ] || entries="${entries}febkosq8 Febkosq8's own keys, for Febkosq8's servers
"
    if [ -n "$entries" ]; then
        while :; do
            tick "SSH keys that can log in as $user" '' "${entries%?}" check_sources
            for source in $answer; do
                case $source in
                    file) ask "File with SSH public keys. Leave empty for none" '' check_key_file; key_file=$answer ;;
                    github) ask_github ;;
                    febkosq8) add_keys=1 ;;
                esac
            done
            # Ticked, but then left empty.
            find_problem check_sources ''
            [ -n "$problem" ] || break
            say ERROR "$problem" >&2
        done
    fi
    add_keys=${add_keys:-0}
    [ -n "$passwordless" ] || { ask_yes "Let $user use sudo without a password?" n; passwordless=$answer; }
    [ -n "$timezone" ] || { ask "Time zone" "$host_timezone" check_timezone; timezone=$answer; }
    skipped harden-ssh || [ -n "$ssh_port" ] || { ask "SSH port" 22 check_ssh_port; ssh_port=$answer; }

    entries=
    [ -n "$tailscale" ] || entries="tailscale Private network. Waits for you to sign in
"
    [ -n "$docker" ] || entries="${entries}docker Runs other containers
"
    [ -n "$node" ] || entries="${entries}node Node.js
"
    [ -n "$pnpm" ] || entries="${entries}pnpm Package manager. Also installs Node.js
"
    [ -n "$pm2" ] || entries="${entries}pm2 Keeps Node.js apps running. Also installs Node.js
"
    [ -n "$cloudflared" ] || entries="${entries}cloudflared Cloudflare Tunnel program
"
    [ -n "$latest_git" ] || entries="${entries}latest-git Newer Git than Ubuntu has
"
    [ -n "$zsh" ] || skipped shell-profile || entries="${entries}zsh The default shell of $user
"
    if [ -n "$entries" ]; then
        tick "Extras to install" '' "${entries%?}" check_anything
        for extra in $answer; do
            case $extra in
                tailscale) tailscale=1 ;;
                docker) docker=1 ;;
                node) node=1 ;;
                pnpm) pnpm=1 node=1 ;;
                pm2) pm2=1 node=1 ;;
                cloudflared) cloudflared=1 ;;
                latest-git) latest_git=1 ;;
                zsh) zsh=1 ;;
            esac
        done
    fi
    tailscale=${tailscale:-0} docker=${docker:-0} node=${node:-0} pnpm=${pnpm:-0} pm2=${pm2:-0}
    cloudflared=${cloudflared:-0} latest_git=${latest_git:-0} zsh=${zsh:-0}
    [ -n "$git_name" ] || { ask "Name for Git commits. Leave empty to skip Git" '' check_git_name; git_name=$answer; }
    [ -z "$git_name" ] || [ -n "$git_email" ] || { ask "Email for Git commits" '' check_git_email; git_email=$answer; }

    template=$(printf '%s\n' "$available" | grep -F "ubuntu-$ubuntu-standard_" | sort -V | tail -n 1)
    features=nesting=1
    if [ "$docker" -eq 1 ] && [ "$privileged" -eq 0 ]; then
        features="$features,keyctl=1"
    fi
    net="name=eth0,bridge=$bridge,ip=$ip${gateway:+,gw=$gateway}${vlan:+,tag=$vlan}"
    # In the order the steps run.
    extras=
    [ "$latest_git" -eq 0 ] || extras="$extras latest-git"
    [ -z "$git_name" ] || extras="$extras git"
    [ "$tailscale" -eq 0 ] || extras="$extras tailscale"
    [ "$zsh" -eq 0 ] || extras="$extras zsh"
    [ "$docker" -eq 0 ] || extras="$extras docker"
    [ "$node" -eq 0 ] || extras="$extras node"
    [ "$pnpm" -eq 0 ] || extras="$extras pnpm"
    [ "$pm2" -eq 0 ] || extras="$extras pm2"
    [ "$cloudflared" -eq 0 ] || extras="$extras cloudflared"
    ssh_keys=$key_file
    [ -z "$github" ] || ssh_keys="$ssh_keys${ssh_keys:+, }github.com/$github ($github_count)"
    [ "$add_keys" -eq 0 ] || ssh_keys="$ssh_keys${ssh_keys:+, }Febkosq8"

    printf '\n'
    printf '  %-16s %s\n' 'Container ID' "$id" 'Host name' "$hostname" 'Template' "$template_storage:vztmpl/$template" \
        'Disk' "$storage, ${disk} GB" 'CPU and memory' "$cores cores, $memory MB, swap $swap MB" \
        'Network' "$net" 'Privileged' "$( [ "$privileged" -eq 1 ] && echo yes || echo no)" \
        'Start on boot' "$( [ "$onboot" -eq 1 ] && echo yes || echo no)" 'User' "$user" \
        'SSH keys' "${ssh_keys:-none}" \
        'Sudo password' "$( [ "$passwordless" -eq 1 ] && echo 'not needed' || echo needed)" \
        'Time zone' "${timezone:-unchanged}" 'SSH port' "${ssh_port:-unchanged}" \
        'Skipped steps' "${skip# }" 'Extras' "${extras# }"
    printf '\n'
    if can_ask; then
        ask_yes "Create the container?" y
        [ "$answer" -eq 1 ] || fail "Stopped. Nothing was created."
    fi

    work_dir=$(mktemp -d)
    temp_sudo_added=0
    user_state=
    steps_done=
    address=
    [ "$ip" = dhcp ] || address=${ip%/*}
    # The start time, as in the state file's name. Such as 25-Dec-2026 12:30:05.
    made=${state_file##*/"$state_script"-}
    made=$(printf '%s\n' "${made:-$(state_stamp)}" | sed 's/\.log$//; s/_/ /; s/-\([0-9][0-9]\)-\([0-9][0-9]\)$/:\1:\2/')
    # 1 from when the container exists until the setup is done, so the note is only ever set on the new container.
    unfinished=0
    trap 'state_rc=$?; cleanup; [ "$unfinished" -eq 0 ] || write_note stopped; rm -rf "$work_dir"; state_end "$state_rc"' 0

    if pveam list "$template_storage" | awk '{ print $1 }' | grep -Fxq "$template_storage:vztmpl/$template"; then
        log "Template $template is already downloaded."
    else
        log "Downloading $template."
        pveam download "$template_storage" "$template" || fail "Could not download $template."
    fi

    log "Creating container $id."
    set -- pct create "$id" "$template_storage:vztmpl/$template" --hostname "$hostname" --ostype ubuntu \
        --cores "$cores" --memory "$memory" --swap "$swap" --rootfs "$storage:$disk" --net0 "$net" \
        --unprivileged "$((1 - privileged))" --features "$features" --onboot "$onboot"
    if [ -n "$key_file$github" ]; then
        # Proxmox takes one file, and refuses one with comment lines.
        { [ -z "$key_file" ] || grep -Ev '^[[:space:]]*(#|$)' "$key_file"; [ -z "$github" ] || printf '%s\n' "$github_keys"; } >"$work_dir/keys"
        set -- "$@" --ssh-public-keys "$work_dir/keys"
    fi
    # With a umask of 077, Proxmox makes the container's /etc unreadable to its network service.
    (umask 022 && "$@") || fail "Proxmox did not create the container."
    step='container start'
    unfinished=1
    write_note running
    if [ "$tailscale" -eq 1 ]; then
        # Tailscale needs the tunnel device. Proxmox 8.1 and newer can pass it through.
        pct set "$id" --dev0 /dev/net/tun ||
            fail "Could not give the container /dev/net/tun. Proxmox 8.1 or newer is needed. Container $id was kept."
    fi
    pct start "$id" || fail "Container $id did not start."

    log "Waiting for the network."
    step=network
    tries=0
    until in_container getent hosts raw.githubusercontent.com >/dev/null 2>&1; do
        tries=$((tries + 1))
        [ "$tries" -lt 60 ] || fail "Container $id has no working network or DNS. Check the bridge, VLAN and address."
        sleep 2
    done
    address=$(in_container hostname -I 2>/dev/null | awk '{ print $1 }' || true)
    step='curl install'
    # shellcheck disable=SC2016 # The container's shell expands these.
    in_container sh -c 'command -v curl >/dev/null 2>&1 || { apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y curl ca-certificates; }' ||
        fail "Could not install curl inside the container."

    # The README gives the reason for this order.
    root_step base-system.sh --defaults ${timezone:+--timezone "$timezone"}
    [ "$latest_git" -eq 0 ] || root_step ubuntu/latest-git.sh
    set -- --defaults --user "$user"
    [ -z "$key_file$github" ] || set -- "$@" --copy-keys-from root
    [ "$add_keys" -eq 0 ] || set -- "$@" --add-keys
    [ "$passwordless" -eq 0 ] || set -- "$@" --passwordless-sudo
    root_step create-user.sh "$@"
    user_home=$(in_container getent passwd "$user" | cut -d: -f6)
    [ -n "$user_home" ] || fail "Could not find the home folder of $user."
    [ -z "$git_name" ] || user_step git.sh --defaults --name "$git_name" --email "$git_email"
    [ "$tailscale" -eq 0 ] || root_step tailscale.sh --defaults
    skipped harden-ssh || root_step harden-ssh.sh --defaults --port "$ssh_port" --user "$user"
    skipped firewall || root_step firewall.sh --defaults
    skipped fail2ban || root_step fail2ban.sh --defaults
    if ! skipped shell-profile; then
        if [ "$zsh" -eq 1 ]; then user_step shell-profile.sh --defaults --default-zsh; else user_step shell-profile.sh --defaults; fi
    fi
    [ "$docker" -eq 0 ] || root_step docker.sh --defaults
    if [ "$node" -eq 1 ]; then
        set -- --defaults
        [ "$pnpm" -eq 0 ] || set -- "$@" --pnpm
        [ "$pm2" -eq 0 ] || set -- "$@" --pm2
        user_step node.sh "$@"
    fi
    [ "$cloudflared" -eq 0 ] || root_step cloudflared.sh
    skipped login-messages || root_step login-messages.sh
    skipped quiet-messages || root_step ubuntu/quiet-messages.sh
    skipped auto-updates || root_step ubuntu/auto-updates.sh --defaults
    step='user password'

    if [ "$passwordless" -eq 0 ]; then
        if ( : </dev/tty ) 2>/dev/null; then
            log "Choose a password for $user. It is needed for sudo."
            state_flush
            pct exec "$id" -- passwd "$user" </dev/tty || warn "The password was not set. Run: pct exec $id -- passwd $user"
        else
            warn "User $user has no password, so sudo will not work yet. Run: pct exec $id -- passwd $user"
        fi
    fi

    address=$(in_container hostname -I 2>/dev/null | awk '{ print $1 }' || true)
    unfinished=0
    write_note finished
    success "Container $id is ready at ${address:-an unknown address}."
    log "Open a shell from this host: pct enter $id"
    skipped harden-ssh || log "Log in over SSH: ssh -p $ssh_port $user@${address:-ADDRESS}"
    log "State files of the steps, inside the container: ${state_given_dir:-$root_state}${user_state:+ and $user_state}"
}

main "$@"
