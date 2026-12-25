#!/bin/sh
# Creates an Ubuntu container on a Proxmox host and runs the Linux setup scripts inside it.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/proxmox/ubuntu-container.sh | sh -s -- --user NAME [options] [--defaults] [--verbose] [--state-dir DIR]
# Run it as root on the Proxmox host. Every option is listed in the README next to this script.
set -eu

version='1.0.0'
title='Proxmox Ubuntu container setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Creates an Ubuntu container on a Proxmox host and runs the Linux setup scripts inside it.'
usage='ubuntu-container.sh --user NAME [--id ID] [--hostname NAME] [--ubuntu VERSION]
  [--template-storage NAME] [--storage NAME] [--disk GB] [--cores N] [--memory MB] [--swap MB]
  [--bridge NAME] [--vlan TAG] [--ip dhcp|ADDRESS/BITS] [--gateway ADDRESS] [--privileged] [--start-on-boot|--no-start-on-boot]
  [--ssh-key-file FILE] [--add-keys] [--passwordless-sudo] [--timezone AREA/CITY] [--ssh-port PORT]
  [--skip STEP] [--tailscale] [--docker] [--node] [--pnpm] [--pm2] [--cloudflared] [--latest-git] [--zsh]
  [--git-name NAME] [--git-email EMAIL] [--defaults] [--verbose] [--state-dir DIR] [--help]'

base_url='https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup'
skippable='harden-ssh firewall fail2ban login-messages auto-updates quiet-messages shell-profile'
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

# Prints a time stamp such as 25Dec2026_01-15-30, with the month always in English.
state_stamp() {
    LC_ALL=C date +%d%b%Y_%H-%M-%S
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
    ls -t "$state_dir" | grep -x "$state_script-[0-9]\{2\}[A-Z][a-z]\{2\}[0-9]\{4\}_[0-9]\{2\}-[0-9]\{2\}-[0-9]\{2\}\.log" | tail -n +11 |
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

# Usage: ask QUESTION DEFAULT. The reply goes into $answer.
ask() {
    answer=$2
    can_ask || return 0
    state_flush
    printf '%s%s: ' "$1" "${2:+ [$2]}" >/dev/tty
    IFS= read -r answer </dev/tty || answer=
    [ -n "$answer" ] || answer=$2
}

# Usage: ask_yes QUESTION DEFAULT. DEFAULT is 1 for yes or 0 for no. The result goes into $answer as 1 or 0.
ask_yes() {
    if [ "$2" -eq 1 ]; then ask "$1 (Y/n)" ''; else ask "$1 (y/N)" ''; fi
    case $answer in
        [Yy]|[Yy][Ee][Ss]) answer=1 ;;
        [Nn]|[Nn][Oo]) answer=0 ;;
        *) answer=$2 ;;
    esac
}

is_number() {
    printf '%s\n' "$1" | grep -Eq '^[1-9][0-9]*$'
}

is_ipv4() {
    printf '%s\n' "$1" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$'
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
    # shellcheck disable=SC2016 # The container's shell expands these.
    in_container runuser -u "$user" -- env HOME="$user_home" USER="$user" LOGNAME="$user" SHELL=/bin/bash XDG_STATE_HOME="$user_home/.local/state" sh -c 'cd "$HOME" || exit 1
f=$(mktemp) || exit 1
curl -fsSL "$1" -o "$f" || { rm -f "$f"; echo "Could not download $1" >&2; exit 1; }
shift; sh "$f" "$@"; rc=$?; rm -f "$f"; exit $rc' sh "$base_url/$script" "$@" ||
        step_failed "$user_state"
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
    printf 'curl -fsSL %s/proxmox/ubuntu-container.sh | sh -s --' "$base_url"
    for value in "$@"; do printf ' %s' "$(shell_quote "$value")"; done
    printf '\n'
}

# Usage: note_text RESULT. Prints the container's note, in Markdown.
note_text() {
    printf '# %s\n\n**%s**\n\n' "$title" "$1"
    printf -- '- %s\n' "Script: \`$state_script.sh\` $version" "Repo: [$repo]($repo)" "Made: $made"
    # shellcheck disable=SC2016 # The backticks are Markdown.
    printf '\n## Command\n\nMakes the same kind of container again, with a new ID.\n\n```sh\n%s\n```\n\n## Details\n\n' "$(rerun_command)"
    # harden-ssh sets the port, so without it SSH stays on 22.
    note_port=22
    skipped harden-ssh || note_port=$ssh_port
    note_dhcp=
    [ "$ip" != dhcp ] || note_dhcp=' (the address comes from DHCP and can change)'
    printf -- '- %s\n' "Host name: \`$hostname\`" "Ubuntu: $ubuntu" "User: \`$user\`" \
        "SSH: \`ssh -p $note_port $user@${address:-ADDRESS}\`$note_dhcp" \
        "Open a shell from the host: \`pct enter $id\`" \
        "Time zone: ${timezone:-unchanged}" \
        "Steps done:$steps_done" "Steps skipped:$skip" "Extras chosen:$extras" \
        "Privileged: $( [ "$privileged" -eq 1 ] && echo yes || echo no)" |
        sed 's/: *$/: none/; s/:  */: /'
    [ "$passwordless" -eq 0 ] || printf -- '- Sudo without a password: yes\n'
    # Double backticks, as a folder name can have a backtick in it.
    printf -- '- State file on the host: `` %s ``\n' "${state_file:-none}"
    printf -- '- State files in the container: `` %s ``\n' "${state_given_dir:-$root_state}" ${user_state:+"$user_state"}
}

# Usage: write_note RESULT. Sets the note of the new container. A note that fails never stops the setup.
write_note() {
    # Proxmox allows 8192 characters and keeps the line breaks.
    pct set "$id" --description "$(note_text "$1")" ||
        warn "Could not write the note of container $id."
}

cleanup() {
    if [ "$temp_sudo_added" -eq 1 ]; then
        in_container rm -f "$temp_sudo" || warn "Could not remove $temp_sudo inside container $id. Remove it yourself."
    fi
}

main() {
    state_start "$@"
    defaults=0
    id='' hostname='' ubuntu='' template_storage='' storage='' disk='' cores='' memory='' swap=''
    bridge='' vlan='' ip='' gateway='' privileged='' onboot=''
    user='' key_file='' add_keys='' passwordless='' timezone='' ssh_port='' skip='' skip_given=0
    tailscale='' docker='' node='' pnpm='' pm2='' cloudflared='' latest_git='' zsh='' git_name='' git_email=''
    while [ $# -gt 0 ]; do
        case $1 in
            --id|--hostname|--ubuntu|--template-storage|--storage|--disk|--cores|--memory|--swap|--bridge|--vlan|--ip|--gateway|--ssh-key-file|--user|--timezone|--ssh-port|--skip|--git-name|--git-email)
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
                    --user) user=$2 ;;
                    --timezone) timezone=$2 ;;
                    --ssh-port) ssh_port=$2 ;;
                    --skip) skip="$skip $2"; skip_given=1 ;;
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
    # The newest long-term version: an even year with .04.
    newest_lts=$(printf '%s\n' "$available" | sed -E 's/^ubuntu-([0-9]+\.[0-9]+)-.*/\1/' |
        awk -F. '$1 % 2 == 0 && $2 == "04"' | sort -n | tail -n 1)
    # A new random host name each run, such as ubuntu-k3f9.
    # Reads exactly 4 bytes: an endless tr </dev/urandom | head pipe can hang when SIGPIPE is ignored.
    default_hostname="ubuntu-$(od -An -N4 -tu1 /dev/urandom | awk '{ for (i = 1; i <= NF; i++) printf "%s", substr("abcdefghijklmnopqrstuvwxyz0123456789", $i % 36 + 1, 1) }')"
    template_storages=$(storages vztmpl)
    disk_storages=$(storages rootdir)
    [ -n "$template_storages" ] || fail "No active storage can hold container templates."
    [ -n "$disk_storages" ] || fail "No active storage can hold container disks."
    host_timezone=$(timedatectl show --property=Timezone --value 2>/dev/null || true)

    # Container questions.
    [ -n "$id" ] || { ask "Container ID" "$(pvesh get /cluster/nextid)"; id=$answer; }
    [ -n "$hostname" ] || { ask "Host name" "$default_hostname"; hostname=$answer; }
    [ -n "$ubuntu" ] || { ask "Ubuntu version. Choices: $(printf '%s\n' "$available" | sed -E 's/^ubuntu-([0-9.]+)-.*/\1/' | sort -un | paste -sd ' ' -)" "$newest_lts"; ubuntu=$answer; }
    [ -n "$template_storage" ] || { ask "Storage for the template. Choices: $(printf '%s\n' "$template_storages" | paste -sd ' ' -)" "$(pick_default "$template_storages" local)"; template_storage=$answer; }
    [ -n "$storage" ] || { ask "Storage for the disk. Choices: $(printf '%s\n' "$disk_storages" | paste -sd ' ' -)" "$(pick_default "$disk_storages" local-lvm)"; storage=$answer; }
    [ -n "$disk" ] || { ask "Disk size in GB" 8; disk=$answer; }
    [ -n "$cores" ] || { ask "CPU cores" 2; cores=$answer; }
    [ -n "$memory" ] || { ask "Memory in MB" 2048; memory=$answer; }
    [ -n "$swap" ] || { ask "Swap in MB. 0 for none" 512; swap=$answer; }
    [ -n "$bridge" ] || { ask "Network bridge" vmbr0; bridge=$answer; }
    [ -n "$vlan" ] || { ask "VLAN tag. Leave empty for none" ''; vlan=$answer; }
    [ -n "$ip" ] || { ask "IP address as ADDRESS/BITS, or dhcp" dhcp; ip=$answer; }
    if [ "$ip" != dhcp ] && [ -z "$gateway" ]; then
        ask "Gateway address" ''
        gateway=$answer
    fi
    [ -n "$privileged" ] || { ask_yes "Make it a privileged container? Root inside is then root on this host" 0; privileged=$answer; }
    [ -n "$onboot" ] || { ask_yes "Start it when Proxmox starts?" 1; onboot=$answer; }

    # Setup questions.
    [ -n "$user" ] || { ask "User to create inside the container" ''; user=$answer; }
    [ -n "$key_file" ] || { ask "File with SSH public keys for $user. Leave empty for none" ''; key_file=$answer; }
    [ -n "$add_keys" ] || { ask_yes "Add Febkosq8's SSH keys?" 0; add_keys=$answer; }
    [ -n "$passwordless" ] || { ask_yes "Let $user use sudo without a password?" 0; passwordless=$answer; }
    [ -n "$timezone" ] || { ask "Time zone" "$host_timezone"; timezone=$answer; }
    if [ "$skip_given" -eq 0 ]; then
        ask "Steps to skip, separated by spaces. Choices: $skippable. Leave empty for none" ''
        skip=" $answer"
    fi
    skipped harden-ssh || [ -n "$ssh_port" ] || { ask "SSH port" 22; ssh_port=$answer; }
    [ -n "$tailscale" ] || { ask_yes "Install Tailscale? It waits for you to sign in" 0; tailscale=$answer; }
    [ -n "$docker" ] || { ask_yes "Install Docker?" 0; docker=$answer; }
    [ -n "$node" ] || { ask_yes "Install Node.js?" 0; node=$answer; }
    if [ "$node" -eq 1 ]; then
        [ -n "$pnpm" ] || { ask_yes "Also install pnpm?" 0; pnpm=$answer; }
        [ -n "$pm2" ] || { ask_yes "Also install PM2?" 0; pm2=$answer; }
    fi
    pnpm=${pnpm:-0} pm2=${pm2:-0}
    [ -n "$cloudflared" ] || { ask_yes "Install Cloudflared?" 0; cloudflared=$answer; }
    [ -n "$latest_git" ] || { ask_yes "Install the latest Git?" 0; latest_git=$answer; }
    skipped shell-profile || [ -n "$zsh" ] || { ask_yes "Install zsh and make it the default shell?" 0; zsh=$answer; }
    zsh=${zsh:-0}
    [ -n "$git_name" ] || { ask "Name for Git commits. Leave empty to skip Git" ''; git_name=$answer; }
    if [ -n "$git_name" ] && [ -z "$git_email" ]; then
        ask "Email for Git commits" ''
        git_email=$answer
    fi

    # Check everything before creating anything.
    [ -n "$user" ] || fail "Give the user to create with --user NAME."
    printf '%s\n' "$user" | grep -Eq '^[a-z_][a-z0-9_-]{0,31}$' && [ "$user" != root ] || fail "Not a valid user name: $user"
    is_number "$id" && [ "$id" -ge 100 ] || fail "Not a valid container ID: $id"
    pvesh get /cluster/nextid --vmid "$id" >/dev/null 2>&1 || fail "ID $id is already in use. Choose another with --id."
    printf '%s\n' "$hostname" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$' || fail "Not a valid host name: $hostname"
    template=$(printf '%s\n' "$available" | grep -F "ubuntu-$ubuntu-standard_" | sort -V | tail -n 1)
    [ -n "$template" ] || fail "No template for Ubuntu $ubuntu. Choose one of: $(printf '%s\n' "$available" | sed -E 's/^ubuntu-([0-9.]+)-.*/\1/' | sort -un | paste -sd ' ' -)"
    printf '%s\n' "$template_storages" | grep -Fxq "$template_storage" || fail "Storage $template_storage cannot hold templates."
    printf '%s\n' "$disk_storages" | grep -Fxq "$storage" || fail "Storage $storage cannot hold container disks."
    for value in "$disk" "$cores" "$memory"; do
        is_number "$value" || fail "Not a valid size: $value"
    done
    [ "$swap" = 0 ] || is_number "$swap" || fail "Not a valid swap size: $swap"
    ip link show "$bridge" >/dev/null 2>&1 || fail "There is no network bridge called $bridge."
    if [ -n "$vlan" ]; then
        is_number "$vlan" && [ "$vlan" -le 4094 ] || fail "Not a valid VLAN tag: $vlan"
    fi
    if [ "$ip" != dhcp ]; then
        is_ipv4 "${ip%/*}" && printf '%s\n' "$ip" | grep -Eq '/([0-9]|[12][0-9]|3[0-2])$' || fail "Not a valid address: $ip. Use ADDRESS/BITS, such as 192.168.1.50/24, or dhcp."
        [ -n "$gateway" ] || fail "A fixed address needs --gateway ADDRESS."
    fi
    [ -z "$gateway" ] || is_ipv4 "$gateway" || fail "Not a valid gateway: $gateway"
    for step in $skip; do
        case " $skippable " in *" $step "*) ;; *) fail "Cannot skip $step. Steps you can skip: $skippable" ;; esac
    done
    if ! skipped harden-ssh; then
        is_number "$ssh_port" && [ "$ssh_port" -le 65535 ] || fail "Not a valid SSH port: $ssh_port"
    fi
    if [ -n "$key_file" ]; then
        [ -f "$key_file" ] || fail "$key_file does not exist."
        grep -Eq '^[^#]*(ssh-|ecdsa-|sk-)[^ ]+ +AAAA' "$key_file" || fail "$key_file has no SSH public keys."
    elif [ "$add_keys" -eq 0 ] && ! skipped harden-ssh; then
        fail "harden-ssh turns off password logins, so $user needs an SSH key. Give --ssh-key-file FILE or --add-keys, or add --skip harden-ssh."
    fi
    if [ -n "$timezone" ]; then
        timedatectl list-timezones | grep -Fxq "$timezone" || fail "Not a time zone: $timezone"
    fi
    if [ -n "$git_name" ] && [ -z "$git_email" ]; then
        fail "Git needs an email too. Give --git-email EMAIL."
    fi
    [ -z "$git_email" ] || [ -n "$git_name" ] || fail "Git needs a name too. Give --git-name NAME."

    features=nesting=1
    if [ "$docker" -eq 1 ] && [ "$privileged" -eq 0 ]; then
        features="$features,keyctl=1"
    fi
    net="name=eth0,bridge=$bridge,ip=$ip${gateway:+,gw=$gateway}${vlan:+,tag=$vlan}"
    extras=
    [ "$tailscale" -eq 0 ] || extras="$extras tailscale"
    [ "$docker" -eq 0 ] || extras="$extras docker"
    [ "$node" -eq 0 ] || extras="$extras node"
    [ "$pnpm" -eq 0 ] || extras="$extras pnpm"
    [ "$pm2" -eq 0 ] || extras="$extras pm2"
    [ "$cloudflared" -eq 0 ] || extras="$extras cloudflared"
    [ "$latest_git" -eq 0 ] || extras="$extras latest-git"
    [ "$zsh" -eq 0 ] || extras="$extras zsh"
    [ -z "$git_name" ] || extras="$extras git"
    ssh_keys=$key_file
    [ "$add_keys" -eq 0 ] || ssh_keys="${key_file:+$key_file, }Febkosq8"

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
        ask_yes "Create the container?" 1
        [ "$answer" -eq 1 ] || fail "Stopped. Nothing was created."
    fi

    work_dir=$(mktemp -d)
    temp_sudo_added=0
    user_state=
    steps_done=
    address=
    [ "$ip" = dhcp ] || address=${ip%/*}
    made=$(state_stamp)
    made=${made%_*}
    # 1 from when the container exists until the setup is done, so the note is only ever set on the new container.
    unfinished=0
    trap 'state_rc=$?; cleanup; [ "$unfinished" -eq 0 ] || write_note "The setup did not finish. It stopped at: $step."; rm -rf "$work_dir"; state_end "$state_rc"' 0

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
    [ -z "$key_file" ] || set -- "$@" --ssh-public-keys "$key_file"
    # With a umask of 077, Proxmox makes the container's /etc unreadable to its network service.
    (umask 022 && "$@") || fail "Proxmox did not create the container."
    step='container start'
    unfinished=1
    write_note "The setup is still running."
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

    root_step base-system.sh --defaults ${timezone:+--timezone "$timezone"}
    set -- --defaults --user "$user"
    [ -z "$key_file" ] || set -- "$@" --copy-keys-from root
    [ "$add_keys" -eq 0 ] || set -- "$@" --add-keys
    [ "$passwordless" -eq 0 ] || set -- "$@" --passwordless-sudo
    root_step create-user.sh "$@"
    user_home=$(in_container getent passwd "$user" | cut -d: -f6)
    [ -n "$user_home" ] || fail "Could not find the home folder of $user."
    [ "$tailscale" -eq 0 ] || root_step tailscale.sh --defaults
    skipped harden-ssh || root_step harden-ssh.sh --defaults --port "$ssh_port" --user "$user"
    skipped firewall || root_step firewall.sh --defaults
    skipped fail2ban || root_step fail2ban.sh --defaults
    skipped login-messages || root_step login-messages.sh
    skipped auto-updates || root_step ubuntu/auto-updates.sh --defaults
    skipped quiet-messages || root_step ubuntu/quiet-messages.sh
    [ "$latest_git" -eq 0 ] || root_step ubuntu/latest-git.sh
    [ "$docker" -eq 0 ] || root_step docker.sh --defaults
    [ "$cloudflared" -eq 0 ] || root_step cloudflared.sh

    # The user's steps call sudo with no one there to type a password, so allow it until they finish.
    if [ "$passwordless" -eq 0 ]; then
        step='temporary sudo rule'
        temp_sudo_added=1
        # shellcheck disable=SC2016 # The container's shell expands these.
        in_container sh -c 'printf "%s ALL=(ALL:ALL) NOPASSWD: ALL\n" "$1" > "$2" && chmod 440 "$2"' sh "$user" "$temp_sudo" ||
            fail "Could not let $user use sudo for setup."
    fi
    if ! skipped shell-profile; then
        if [ "$zsh" -eq 1 ]; then user_step shell-profile.sh --defaults --default-zsh; else user_step shell-profile.sh --defaults; fi
    fi
    [ -z "$git_name" ] || user_step git.sh --defaults --name "$git_name" --email "$git_email"
    if [ "$node" -eq 1 ]; then
        set -- --defaults
        [ "$pnpm" -eq 0 ] || set -- "$@" --pnpm
        [ "$pm2" -eq 0 ] || set -- "$@" --pm2
        user_step node.sh "$@"
    fi
    cleanup
    temp_sudo_added=0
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
    write_note "The setup finished."
    success "Container $id is ready at ${address:-an unknown address}."
    log "Open a shell from this host: pct enter $id"
    skipped harden-ssh || log "Log in over SSH: ssh -p $ssh_port $user@${address:-ADDRESS}"
    log "State files of the steps, inside the container: ${state_given_dir:-$root_state}${user_state:+ and $user_state}"
}

main "$@"
