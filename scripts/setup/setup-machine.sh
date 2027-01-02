#!/bin/sh
# Sets up this machine, new or set up already: finds what is set up here, and runs the newest version of each setup script that you tick.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/setup-machine.sh | sudo sh -s -- [--steps <stepName>,<stepName>] [--uninstall <stepName>,<stepName>] [--delete-data <stepName>,<stepName>] [--user <userName>] [--no-system-update] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.7.0'
title='Machine setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Sets up this machine, new or set up already: finds what is set up here, and runs the newest version of each setup script that you tick.'
usage='setup-machine.sh [--steps <stepName>,<stepName>] [--uninstall <stepName>,<stepName>] [--delete-data <stepName>,<stepName>] [--user <userName>] [--no-system-update] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'
base_url='https://github.com/febkosq8/utils-scripts/releases/latest/download'

# Each step is the script with that name. They run in this order: SSH before the firewall and Fail2Ban, as those read its port. A new
# setup script goes in here, in look_around and in step_about, and in user_steps when it must run without root.
all_steps='base-system create-user latest-git git tailscale harden-ssh firewall fail2ban shell-profile node docker cloudflared login-messages vscode-tunnel remote-desktop quiet-messages auto-updates'
user_steps='git shell-profile node vscode-tunnel'
# The steps whose script has --uninstall. Without the other ones, the user could be locked out or the machine would be open. Each one here
# needs a text in uninstall_text.
uninstall_steps='latest-git tailscale fail2ban shell-profile node docker cloudflared login-messages vscode-tunnel remote-desktop quiet-messages auto-updates'
# Those of them whose script also has --delete-data. Each one needs its folders and its question in questions.sh.
data_steps='tailscale node docker cloudflared vscode-tunnel'

# What the list says about a step. The third is for a script that leaves no mark, so nobody can tell who set it up.
by_us='Set up by our script'
not_by_us='Set up, not by our script'
by_someone='Set up'
not_there='Not set up'
# The longest note that fits next to those in 80 columns.
note_width=28

# The name in the log lines and of the state file.
state_script='setup-machine'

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

# Usage: check_names NAMES ALLOWED PROBLEM. NAMES has commas and ALLOWED has spaces between them. PROBLEM is for printf.
check_names() {
    set -f
    # The extra comma keeps an empty last entry, so that it is refused too.
    given_names="$1,"
    IFS=,
    for given_name in $given_names; do
        case " $2 " in *" $given_name "*) continue ;; esac
        # shellcheck disable=SC2059 # It is one of the texts below.
        printf "$3 Use one or more of these, separated by commas: %s\n" "$given_name" "$(printf '%s\n' "$2" | sed 's/ /, /g')"
        return 0
    done
}

check_steps() {
    check_names "$1" "$all_steps" "There is no step '%s'."
}

check_uninstall() {
    check_names "$1" "$uninstall_steps" "The step '%s' cannot be uninstalled."
}

check_data() {
    check_names "$1" "$data_steps" "The step '%s' has no data to delete."
}

# Usage: steps_in_order NAMES. Prints the steps of NAMES, which has commas, each once and in the order of $all_steps.
steps_in_order() {
    for step in $all_steps; do
        case ",$1," in *",$step,"*) printf '%s\n' "$step" ;; esac
    done | paste -sd ' ' -
}

# Without any tick, the run can still uninstall something.
check_picked() {
    [ -n "$1" ] || [ -n "$(steps_to_offer "$1")" ] || echo "Tick at least one step. To stop without a change, press Ctrl-C."
}

check_user() {
    getent passwd "$1" >/dev/null || printf "User '%s' does not exist.\n" "$1"
}

is_user_step() {
    case " $user_steps " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

# Usage: as_user COMMAND... Runs a command as $user, who gets nothing from the environment of root, such as SUDO_USER or NVM_DIR.
# It starts in the home folder, as Git stops in a folder that the user cannot read, such as /root. So give every path in full.
as_user() {
    # shellcheck disable=SC2016 # The user's shell expands these.
    runuser -u "$user" -- env -i HOME="$user_home" USER="$user" LOGNAME="$user" SHELL="$user_shell" PATH="$PATH" \
        TERM="${TERM:-dumb}" ${LANG:+"LANG=$LANG"} ${NO_COLOR:+"NO_COLOR=$NO_COLOR"} \
        sh -c 'cd "$HOME" 2>/dev/null || cd /; exec "$@"' sh "$@"
}

# Finds the user for the steps that run without root. Back in the menu after a run, it stays the same one, unless a step added or removed
# a user. Then it is found as in a new start.
pick_user() {
    login_names=$(login_users)
    if [ -n "$user_given" ]; then
        user=$user_given
        from_flag "User for the steps without root" --user "$user"
    elif [ -n "$user" ] && [ "$login_names" = "$login_names_before" ]; then
        log "User for the steps without root: '$user', the same as before."
    elif [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ] && getent passwd "$SUDO_USER" >/dev/null; then
        user=$SUDO_USER
        log "User for the steps without root: '$user', who called sudo."
    elif [ -z "$login_names" ]; then
        user=root
        log "This machine has no normal user, so the steps for a user run as 'root'."
    elif [ "$(printf '%s\n' "$login_names" | wc -l)" -eq 1 ]; then
        user=$login_names
        log "User for the steps without root: '$user', the only normal user."
    else
        can_ask || fail "This machine has more than one normal user: $(printf '%s\n' "$login_names" | paste -sd ' ' -). Choose one with --user <userName>."
        table_rows 'User|ID|Home' "$(printf '%s\n' "$login_names" | user_rows)"
        choose "User for the steps without root" '' "$table_body" "$table_head"
        [ -z "$back" ] || return 0
        user=$answer
    fi
    login_names_before=$login_names
    # A step can also have changed these.
    user_home=$(home_of "$user")
    user_shell=$(getent passwd "$user" | cut -d: -f7)
    user_shell=${user_shell:-/bin/sh}
}

# Usage: ssh_sets WORDS. Succeeds when the settings of the SSH server have a line that starts with one of WORDS, for grep -E. The files of
# our scripts do not count, and neither does the one that a cloud image comes with.
ssh_sets() {
    for ssh_file in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
        case $ssh_file in */00-harden-ssh.conf|*/10-login-messages.conf|*/50-cloud-init.conf) continue ;; esac
        ! grep -Eiqs "^[[:space:]]*($1)" "$ssh_file" || return 0
    done
    return 1
}

# Usage: user_has_line PATTERN. Looks in the .bashrc of $user, as that user.
user_has_line() {
    as_user grep -qs -e "$1" "$user_home/.bashrc"
}

# Usage: user_has_block NAME. The same for a block of update_block.
user_has_block() {
    as_user grep -Fxqs -e "$(block_marks "$1")" "$user_home/.bashrc"
}

# Usage: user_has_file PATH. The same for a file in the home folder.
user_has_file() {
    as_user ls "$user_home/$1" >/dev/null 2>&1
}

# Usage: step_about STEP. Sets $step_group to its group in the list, and $step_help to what it does for the user. The steps of a group stand
# next to each other in $all_steps. A help text has at most 45 characters, so that it fits in 80 columns with most notes behind it.
step_about() {
    case $1 in
        base-system|create-user|latest-git|git) step_group=System ;;
        tailscale|harden-ssh|firewall|fail2ban) step_group='Network and security' ;;
        shell-profile|node|docker|cloudflared) step_group='Shell and apps' ;;
        login-messages|vscode-tunnel|remote-desktop) step_group='Remote access' ;;
        quiet-messages|auto-updates) step_group='Messages and updates' ;;
    esac
    case $1 in
        base-system)
            step_help='Updates the system and adds basic tools'
            [ "$no_system_update" -eq 0 ] || step_help='Adds basic tools that are missing' ;;
        create-user) step_help='A user with sudo and SSH keys' ;;
        latest-git) step_help='The newest Git from a trusted source' ;;
        git) step_help='Your name, email and signing for commits' ;;
        tailscale) step_help='Private access to this machine from anywhere' ;;
        harden-ssh) step_help='Own SSH port, only chosen users log in' ;;
        firewall) step_help='Blocks what comes in, except SSH' ;;
        fail2ban) step_help='Bans addresses with many failed SSH logins' ;;
        shell-profile) step_help='Handy settings for Bash and zsh' ;;
        node) step_help='Node.js with nvm, and pnpm or PM2' ;;
        docker) step_help='Runs apps in containers' ;;
        cloudflared) step_help='Puts apps online with Cloudflare Tunnel' ;;
        login-messages) step_help='Banner before an SSH login, summary after it' ;;
        vscode-tunnel) step_help='Opens this machine in VS Code or a browser' ;;
        remote-desktop) step_help='Opens the desktop from another computer' ;;
        quiet-messages) step_help='Hides the welcome text and package news' ;;
        auto-updates) step_help='Installs updates every day' ;;
    esac
}

# Prints $rows as lines for $tick_list. The note goes behind the help text.
list_rows() {
    printf '%s' "$rows" | while IFS="$back_tab" read -r step found note; do
        step_about "$step"
        case $found in
            "$not_by_us") found_color=$color_yellow ;;
            "$not_there") found_color=$color_dim ;;
            *) found_color=$color_green ;;
        esac
        printf '%s\t%s\t%s\t%s\t%s\n' "$step" "$step_group" "$found" "$found_color" "$step_help${note:+ ($note)}"
    done
}

# Usage: add_row STEP [tick|untick]. Adds a row to the table, with $found and $note. It starts ticked when it is set up, or as the second
# word says.
add_row() {
    rows="$rows$1$back_tab$found$back_tab$note$back_nl"
    case ${2:-$found} in untick|"$not_there") row_tick=without ;; *) row_tick=with ticked="$ticked${ticked:+ }$1" ;; esac
    debug "Step '$1': $found.${note:+ $note.} It starts $row_tick a tick."
    found=$not_there note=
}

# Looks for the tools that base-system.sh installs, and sets $found and $note.
look_for_tools() {
    set -- vim curl wget gpg ping htop unzip jq rsync tmux dig sudo
    tools_missing=
    for tool in "$@"; do
        ! command -v "$tool" >/dev/null 2>&1 || continue
        tools_missing="$tools_missing${tools_missing:+, }$tool"
    done
    found=$by_someone note='Updates all packages'
    [ "$no_system_update" -eq 0 ] || note='Updates no packages'
    [ -n "$tools_missing" ] || return 0
    found=$not_there note="Missing: $tools_missing"
    debug "Tools of base-system that are missing: '$tools_missing'."
    [ "${#note}" -gt "$note_width" ] || return 0
    # Only whole names, with room for the end.
    note=$(printf "%.$((note_width - 4))s" "$note")
    note="${note%,*}, ..."
}

# Looks at the machine and makes the rows. It reads only the files, services and commands that show if something is set up. The settings
# are the work of each script itself. $problem stays empty, for once.
look_around() {
    # With --verbose its debug lines show how far it is, and they would mix with a spinner.
    [ "$verbose" -eq 1 ] || busy_start 'Looking at this machine...'
    rows='' ticked='' found=$not_there note='' problem=
    without_ssh=
    command -v sshd >/dev/null 2>&1 || without_ssh=untick
    ufw_on='' ufw_rules=''
    if command -v ufw >/dev/null 2>&1; then
        show_read ufw status
        case $(LC_ALL=C ufw status 2>/dev/null) in *'Status: active'*) ufw_on=1 ;; esac
        show_read ufw show added
        ufw_rules=$(LC_ALL=C ufw show added 2>/dev/null | grep '^ufw ') || :
    fi

    look_for_tools
    add_row base-system tick

    our_user=
    for login_name in $(login_users); do
        [ ! -e "/etc/sudoers.d/90-$login_name" ] || our_user=1
    done
    if [ -n "$our_user" ]; then
        found=$by_us
        add_row create-user
    else
        [ -z "$(login_users)" ] || found=$not_by_us
        note='Makes or changes a user'
        add_row create-user untick
    fi

    if is_managed /etc/apt/sources.list.d/debian-backports.sources; then
        found=$by_us
    elif grep -rqs 'git-core/ppa' /etc/apt/sources.list /etc/apt/sources.list.d; then
        found=$by_someone
    fi
    add_row latest-git

    if as_user git config --global user.name >/dev/null 2>&1 || as_user git config --global user.email >/dev/null 2>&1; then found=$by_someone; fi
    add_row git

    if is_managed /etc/sysctl.d/99-tailscale.conf; then
        found=$by_us
    elif command -v tailscale >/dev/null 2>&1; then
        found=$by_someone
    fi
    add_row tailscale

    if [ -e /etc/ssh/sshd_config.d/00-harden-ssh.conf ]; then
        found=$by_us
    elif ssh_sets 'Port[[:space:]]|AllowUsers[[:space:]]|PasswordAuthentication[[:space:]]+no'; then
        found=$not_by_us
    fi
    note='Ends root, password login'
    [ -z "$without_ssh" ] || note='Needs an SSH server'
    add_row harden-ssh "$without_ssh"

    case $ufw_rules in
        *" comment '$fus_mark"*) found=$by_us ;;
        ?*) found=$not_by_us ;;
        *) [ -z "$ufw_on" ] || found=$not_by_us ;;
    esac
    firewall_off=$without_ssh
    if [ -n "$without_ssh" ]; then
        note='Needs an SSH server'
    elif [ -z "$ufw_on" ]; then
        firewall_off=untick
        note='UFW is off'
    fi
    add_row firewall "$firewall_off"

    if [ -e /etc/fail2ban/jail.d/zz-sshd.local ]; then
        found=$by_us
    elif [ -e /etc/fail2ban/jail.local ] || command -v fail2ban-client >/dev/null 2>&1; then
        found=$not_by_us
    fi
    [ -z "$without_ssh" ] || note='Needs an SSH server'
    add_row fail2ban "$without_ssh"

    # Settings that were pasted by hand have the same lines around them.
    ! user_has_block .bashrc || found=$by_someone
    add_row shell-profile

    node_elsewhere=
    # shellcheck disable=SC2016 # The user's shell expands these.
    if user_has_block node; then
        found=$by_us
    elif user_has_file .nvm/nvm.sh; then
        found=$not_by_us
    elif as_user sh -c 'command -v node' >/dev/null 2>&1 || user_has_line '^[^#]*nvm\.sh'; then
        found=$not_by_us node_elsewhere=untick note='Node.js is from elsewhere'
    fi
    add_row node "$node_elsewhere"

    ! command -v docker >/dev/null 2>&1 || found=$by_someone
    add_row docker

    if is_managed /etc/apt/sources.list.d/cloudflared.list; then
        found=$by_us
    elif command -v cloudflared >/dev/null 2>&1; then
        found=$by_someone
    fi
    add_row cloudflared

    if [ -e /etc/ssh/sshd_config.d/10-login-messages.conf ]; then
        found=$by_us
    elif [ -e /etc/ssh/sshrc ] || ssh_sets 'Banner[[:space:]]+/'; then
        found=$not_by_us
    fi
    [ -z "$without_ssh" ] || note='Needs an SSH server'
    add_row login-messages "$without_ssh"

    if user_has_file .local/bin/code; then
        found=$by_us
    elif user_has_file .config/systemd/user/code-tunnel.service; then
        found=$not_by_us
    fi
    if [ "$user" = root ]; then note='Needs a normal user'; add_row vscode-tunnel untick; else add_row vscode-tunnel; fi

    case $ufw_rules in
        *" comment '${fus_mark}Remote Desktop over"*) found=$by_us ;;
        *) ! command -v xrdp >/dev/null 2>&1 || found=$not_by_us ;;
    esac
    [ -n "$ufw_on" ] || note='Needs UFW on'
    find_desktops
    if [ -n "$desktops_found" ]; then
        tick_blocked=
        add_row remote-desktop
    else
        tick_blocked=remote-desktop note='Needs a desktop'
        add_row remote-desktop untick
    fi

    if grep -Eqs '^#.*pam_motd\.so' /etc/pam.d/sshd /etc/pam.d/system-login && ! grep -Eqs '^[^#].*pam_motd\.so' /etc/pam.d/sshd /etc/pam.d/system-login; then
        found=$by_someone
    fi
    add_row quiet-messages

    if [ -e /etc/apt/apt.conf.d/52auto-updates ] || [ -e /etc/systemd/system/auto-updates.service ] || is_managed /etc/dnf/automatic.conf; then
        found=$by_us
    elif command -v apt-config >/dev/null 2>&1; then
        show_read apt-config dump
        ! apt-config dump 2>/dev/null | grep -q '^APT::Periodic::Unattended-Upgrade "[1-9]' || found=$not_by_us
    elif command -v dnf >/dev/null 2>&1; then
        # It succeeds when one of them is on.
        show_read systemctl is-enabled dnf-automatic.timer dnf-automatic-install.timer dnf5-automatic.timer
        ! systemctl is-enabled --quiet dnf-automatic.timer dnf-automatic-install.timer dnf5-automatic.timer 2>/dev/null || found=$not_by_us
    fi
    add_row auto-updates
    busy_stop
}

# Offers the ticks of the last run as the defaults, when they differ from the ones that look_around set.
offer_ticks() {
    save_from=$save_lines save_name=steps
    save_find || return 0
    tick_before "$all_steps" "$ticked"
    if [ "$tick_on" = " $ticked " ]; then
        debug "The ticks of the last run are the same as the ones of now, so there is no question about them."
        save_from=
        return 0
    fi
    steps_gone=$(printf '%s\n' "${back_value%%|*}" | tr ' ' '\n' | while IFS= read -r step; do
        case " $all_steps " in *" $step "*) ;; *) printf '%s\n' "$step" ;; esac
    done | paste -sd ' ' -)
    save_offer
    [ -z "$save_from" ] || [ -z "$steps_gone" ] || log "Left out, as there is no such step anymore: '$steps_gone'."
}

# Usage: steps_to_offer PICKED. Prints the steps that are set up here and can be uninstalled, but are not in PICKED. A step that look_around
# did not tick itself is left out, such as a Node.js from elsewhere, as our script cannot remove that. So are settings that it did not make.
steps_to_offer() {
    for step in $uninstall_steps; do
        case " $ticked " in *" $step "*) ;; *) continue ;; esac
        case $step:$back_nl$rows in
            login-messages:*"$back_nl$step$back_tab$not_by_us"*|auto-updates:*"$back_nl$step$back_tab$not_by_us"*) continue ;;
        esac
        case " $1 " in *" $step "*) ;; *) printf '%s\n' "$step" ;; esac
    done
}

# Usage: uninstall_text STEP. Prints what goes away and what stays.
uninstall_text() {
    case $1 in
        latest-git) echo "Its package source goes. Git itself stays, but gets only the updates of the system" ;;
        tailscale) echo "Connections over Tailscale end, also this one if it is one" ;;
        fail2ban) echo "Failed logins are then not banned anymore" ;;
        shell-profile) echo "Our settings leave .bashrc and .zshrc. Your own lines and zsh stay" ;;
        node) echo "This removes nvm, all its Node.js versions and global packages, PM2, and their lines in .bashrc and .zshrc" ;;
        docker) echo "All containers stop" ;;
        cloudflared) echo "Its tunnels stop, also one that you log in over. A tunnel with a token needs that token again" ;;
        login-messages) echo "The banner before an SSH login and the summary after it go" ;;
        vscode-tunnel) echo "The tunnel stops, and its sign-in is removed" ;;
        remote-desktop) echo "Open remote sessions end. The desktop itself stays" ;;
        quiet-messages) echo "The welcome text of the system and the package news of Ubuntu show again" ;;
        auto-updates) echo "Security updates then do not install by themselves anymore, unless the system has its own settings for it" ;;
    esac
}

# Usage: ask_step_data STEP. Asks if the data of STEP stays, when it has some and no option told it. A STEP whose data must go is added to
# $data_gone.
ask_step_data() {
    case " $data_gone " in *" $1 "*) from_flag "Keep the data of '$1'" --delete-data no; return 0 ;; esac
    ask_delete_data "$1" "$user_home"
    [ -z "$back" ] || return 0
    [ "$delete_data" -eq 0 ] || data_gone="$data_gone${data_gone:+ }$1"
}

# Asks for each step that lost its tick if it must be uninstalled, and sets $removed.
pick_removed() {
    for step in $(steps_to_offer "$picked"); do
        ask_yes "'$step' is set up here but not ticked. Uninstall it? $(uninstall_text "$step")" n
        [ -z "$back" ] || return 0
        if [ "$answer" -eq 0 ]; then
            debug "'$step' stays as it is."
            continue
        fi
        removed="$removed${removed:+ }$step"
        ask_step_data "$step"
        [ -z "$back" ] || return 0
    done
}

# Asks for the steps, and sets $picked.
pick_steps() {
    log "Looking at what is set up on $this_machine."
    once 'rows ticked tick_blocked problem' look_around "$user"
    offer_ticks
    [ -z "$back" ] || return 0
    log "A ticked step runs the newest version of its script. '$by_someone' without more words means that nobody can tell who did it."
    [ -z "$(steps_to_offer '')" ] || log "If you untick a step that is set up here, you are asked if it must be uninstalled, and then if its data stays."
    table_rows 'Step|Current state|Note' "${rows%"$back_nl"}"
    save_as=steps
    tick_list=$(list_rows)
    tick "Steps to run" "$ticked" "$table_body" check_picked "$table_head"
    tick_blocked='' tick_list=
    picked=$answer
}

# With --no-system-update, prints each step of $picked that updates packages all the same, with a tab and the reason behind it.
still_updates() {
    [ "$no_system_update" -eq 1 ] || return 0
    for step in $picked; do
        case $step in
            latest-git) printf '%s\t%s\n' "$step" "It still updates Git and what Git needs, as that is its only job. On Arch it does not run." ;;
            tailscale|docker) printf '%s\t%s\n' "$step" "If it is not installed yet, its own installer runs, which can also update a package." ;;
            auto-updates) printf '%s\t%s\n' "$step" "It updates nothing now, but turns on updates for every day." ;;
        esac
    done
}

# Prints the rows of the review page, with a tab between the cells: what happens, the step and the details.
review_rows() {
    for step in $picked; do
        step_about "$step"
        printf 'Set up\t%s\t%s\n' "$step" "$step_help"
    done
    [ "$no_system_update" -eq 0 ] || printf 'Skip\tsystem update\t%s\n' "$update_skipped"
    for step in $removed; do printf 'Uninstall\t%s\t%s\n' "$step" "$(uninstall_text "$step")"; done
    for step in $data_gone; do
        printf 'Delete data\t%s\t%s\n' "$step" "$(data_folders "$step" "$user_home" | paste -sd ' ' -)"
    done
    case " $picked " in *' harden-ssh '*) printf 'Take care\tharden-ssh\t%s\n' "It $ssh_warning" ;; esac
    case " $picked " in
        *' auto-updates '*)
            printf 'Take care\tauto-updates\t%s\n' "It can restart this machine after an update that needs it. It asks about that." ;;
    esac
    still_updates | sed "s/^/Take care$back_tab/"
    printf 'Take care\tany step\t%s\n' "$cut_warning"
}

# Prints the review page: all that happens after a yes. What goes away is yellow, and data that is deleted is red.
show_review() {
    table_rows 'Action|Step|Details' "$(review_rows)"
    list_head=$table_head tick_entries=$table_body
    tick_look
    tick_side=2
    gap
    table_fit 0 | awk -v head="$color_bold$color_magenta" -v green="$color_green" -v yellow="$color_yellow" -v red="$color_red" \
        -v off="$color_off" '
        { kind = substr($0, 1, 1); text = substr($0, 2) }
        kind == "#" { color = head }
        kind == "=" { color = text ~ /^Set up/ ? green : text ~ /^Delete/ ? red : yellow }
        # Only the first cell of a step that is set up has a color.
        color == green && kind == "=" { print "  " green substr(text, 1, 6) off substr(text, 7); next }
        color == green { print "  " text; next }
        { print "  " color text off }'
    line_before='' file_gap=''
}

# All questions. With $ the user goes back from the last one to the table.
questions() {
    if [ -n "$picked$removed" ]; then
        [ -z "$picked" ] || from_flag "Steps" --steps "$picked"
        [ -z "$removed" ] || from_flag "Uninstall" --uninstall "$removed"
        for step in $picked $removed; do
            is_user_step "$step" || continue
            pick_user
            [ -z "$back" ] || return 0
            break
        done
        for step in $removed; do
            ask_step_data "$step"
            [ -z "$back" ] || return 0
        done
    else
        pick_user
        [ -z "$back" ] || return 0
        pick_steps
        [ -z "$back" ] || return 0
        ! can_ask || pick_removed
        [ -z "$back" ] || return 0
        if [ -z "$picked$removed" ]; then
            log "No step is ticked and nothing is to be uninstalled, so there is nothing to do."
            exit "${last_code:-0}"
        fi
    fi
    # What is uninstalled goes last, so that a step such as firewall can first open another way in.
    jobs=$picked
    for step in $removed; do jobs="$jobs${jobs:+ }uninstall:$step"; done
    # shellcheck disable=SC2086 # One word for each step.
    set -- $jobs
    step_count=$#
    ssh_warning="turns root login and password login off, unless you say yes to them."
    ssh_warning="$ssh_warning So first make sure that you can log in with an SSH key."
    cut_warning="If you are connected over SSH, run this in tmux or on the console, as a step can cut the connection."
    cut_warning="$cut_warning In tmux, 'tmux attach' then brings you back."
    update_skipped='Installed packages keep their version, because of --no-system-update.'
    if ! can_ask; then
        [ -z "$picked" ] || log "Steps: $picked"
        [ "$no_system_update" -eq 0 ] || log "The system update is skipped. $update_skipped"
        still_updates | while IFS="$back_tab" read -r step text; do warn "The step '$step': $text"; done
        [ -z "$removed" ] || warn "To uninstall: $removed"
        [ -z "$data_gone" ] || warn "Their data is deleted too: $data_gone"
        case " $picked " in *' harden-ssh '*) warn "The step 'harden-ssh' $ssh_warning" ;; esac
        warn "$cut_warning"
        return 0
    fi
    show_review
    ask_buttons "Run '$step_count' step$([ "$step_count" -eq 1 ] || echo s) now?" y Run Cancel
    [ -z "$back" ] || return 0
    if [ "$answer" -eq 0 ]; then
        # After an earlier run in the menu, its exit code counts.
        [ -z "$last_code" ] || { log "No more steps run."; exit "$last_code"; }
        state_no=1
        exit 1
    fi
    save_write
}

# Downloads the script of $step to $step_file. Returns 1 when that does not work.
download_step() {
    step_error=$(curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 10 --max-time 30 -o "$step_file" "$base_url/$step.sh" 2>&1 </dev/null) || {
        error "Could not download '$step.sh': $(printf '%s\n' "${step_error:-curl failed.}" | head -n 1)"
        return 1
    }
    # shellcheck disable=SC2016 # The last line of each script is this text.
    [ "$(tail -n 1 "$step_file" 2>/dev/null)" = 'main "$@"' ] || { error "The download of '$step.sh' is not complete."; return 1; }
    log "Downloaded '$step.sh' version '$(sed -n "s/^version='\(.*\)'$/\1/p" "$step_file" | head -n 1)'."
}

# Sets $step to the name of the step in $job, and $step_label to what the user sees for it.
read_job() {
    step=${job#uninstall:} step_label=$job
    [ "$step" = "$job" ] || step_label="uninstall $step"
}

# Runs the script of $step. Its exit code goes into $step_code.
run_step() {
    set --
    # Some scripts ask nothing, so they do not know this option.
    [ "$defaults" -eq 0 ] || ! grep -q '^usage=.*\[--defaults\]' "$step_file" || set -- --defaults
    if [ "$step" != "$job" ]; then
        set -- "$@" --uninstall
        case " $data_gone " in *" $step "*) set -- "$@" --delete-data ;; esac
    elif ! can_ask; then
        # A sign-in needs a person, so a run that asks nothing leaves it out.
        case $step in
            tailscale) set -- "$@" --tailscale-sign-in-later ;;
            vscode-tunnel) set -- "$@" --vscode-tunnel-sign-in-later ;;
        esac
    fi
    # The other steps get it as FEBKOSQ8_NO_SYSTEM_UPDATE, for install_packages of common.sh.
    [ "$no_system_update" -eq 0 ] || ! grep -q '^usage=.*\[--no-system-update\]' "$step_file" || set -- "$@" --no-system-update
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    [ "$state_off" -eq 0 ] || set -- "$@" --no-state-file
    # FEBKOSQ8_SETUP_STEPS is for warn_session of common.sh, for tick_start of questions.sh and for tailscale.sh.
    if is_user_step "$step"; then
        say RUN "As user '$user': $(command_text sh "$step.sh" "$@")"
        # The user must be able to read it.
        chmod 644 "$step_file"
        set -- as_user env "FEBKOSQ8_SETUP_STEPS=$jobs" "FEBKOSQ8_NO_SYSTEM_UPDATE=$no_system_update" sh "$step_file" "$@"
    else
        # Not for a step of the user, as that folder can belong to root.
        [ -z "$state_given_dir" ] || set -- "$@" --state-dir "$state_given_dir"
        say RUN "$(command_text sh "$step.sh" "$@")"
        set -- env "FEBKOSQ8_SETUP_STEPS=$jobs" "FEBKOSQ8_NO_SYSTEM_UPDATE=$no_system_update" sh "$step_file" "$@"
    fi
    step_code=0
    if ( : </dev/tty ) 2>/dev/null; then
        on_terminal "$@" || step_code=$?
    else
        "$@" </dev/null || step_code=$?
        line_before='' file_gap=''
    fi
}

# Keeps $job for the command that runs what is not done.
keep_left() {
    if [ "$step" = "$job" ]; then
        steps_left="$steps_left${steps_left:+,}$step"
    else
        removed_left="$removed_left${removed_left:+,}$step"
        case " $data_gone " in *" $step "*) data_left="$data_left${data_left:+,}$step" ;; esac
    fi
}

# Runs everything in $jobs, also after one that failed.
run_steps() {
    # Only root can change this folder. The scripts in it are public.
    work_dir=$(mktemp -d)
    trap 'state_rc=$?; rm -rf "$work_dir"; state_end "$state_rc"' 0
    chmod 755 "$work_dir"
    state_left='' state_hook=show_results
    docker_before=$(docker_users)
    # Some steps run commands as a user, who may not be able to read the folder that this was started in.
    cd /
    status_repair=1
    for job in $jobs; do
        read_job
        step_at=$((steps_ended + 1))
        state_where="step $step_at of $step_count ($step_label)"
        step_t0=$(date +%s)
        step_file=$work_dir/$step.sh
        step_name "$step_label"
        # That also sets $step.
        read_job
        status_start "Step $step_at of $step_count: $step_shown" "$step_t0"
        gap
        printf '%s=== Step %s of %s: %s ===%s\n' "$color_bold" "$step_at" "$step_count" "$step_label" "$color_off"
        line_before='' file_gap=''
        step_result=Failed
        if ! download_step; then
            step_note='No download'
        else
            run_step
            # The script was stopped by Ctrl-C, Ctrl-\, a closed terminal or a TERM signal, and that is meant for all of it.
            case $step_code in 129|130|131|143) exit "$step_code" ;; esac
            step_note="Exit code '$step_code'"
            [ "$step_code" -ne 0 ] || step_result=Done step_note=
        fi
        rm -f "$step_file"
        results="$results$step_label$back_tab$step_result$back_tab$(took "$step_t0")$back_tab$step_note$back_nl"
        if [ "$step_result" = Done ]; then steps_done="$steps_done $step"; else keep_left; fi
        steps_ended=$step_at
    done
    state_where='' state_hook=status_stop
    rm -rf "$work_dir"
    trap state_end 0
    show_results
}

# Prints the users who can run Docker without sudo.
docker_users() {
    getent group docker | cut -d: -f4
}

# Says once what the steps that worked left to warn_session.
warn_at_end() {
    case "$steps_done " in
        *' harden-ssh '*|*' firewall '*)
            show_read sshd -T
            ssh_settings=$(sshd -T 2>/dev/null) || ssh_settings=
            ssh_port=$(printf '%s\n' "$ssh_settings" | awk 'tolower($1) == "port" && !found++ { print $2 }')
            # With AllowUsers, only its users can log in. A name in it can have an address behind it.
            ssh_user=$(printf '%s\n' "$ssh_settings" | awk -v wanted="${user:-${SUDO_USER:-}}" '
                tolower($1) == "allowusers" && $2 !~ /[*?!]/ { sub(/@.*/, "", $2); last = $2; if (last == wanted) found = 1 }
                END { print (found || last == "" ? wanted : last) }')
            warn "Keep this session open. Test from a new terminal: ssh -p ${ssh_port:-<sshPort>} ${ssh_user:-<userName>}@<address>" ;;
    esac
    case "$steps_done " in
        *' shell-profile '*|*' node '*|*' login-messages '*) ;;
        # Docker needs it only when a user was added.
        *' docker '*) [ "$(docker_users)" != "$docker_before" ] || return 0 ;;
        *) return 0 ;;
    esac
    warn "Log out and in again, or open a new SSH session, to use the new settings."
}

# Prints the table with the results. state_end also runs this after a Ctrl-C. The steps that did not end are in it too.
show_results() {
    status_stop
    # A Ctrl-C during a step comes while the terminal belongs to that step.
    [ -z "$state_file" ] || [ "$state_copying" -eq 1 ] || state_resume
    step_at=0
    for job in $jobs; do
        read_job
        step_at=$((step_at + 1))
        [ "$step_at" -gt "$steps_ended" ] || continue
        step_result='Not run'
        [ "$step_at" -ne $((steps_ended + 1)) ] || step_result=Stopped
        results="$results$step_label$back_tab$step_result$back_nl"
        keep_left
    done
    table_rows 'Step|Result|Time|Note' "${results%"$back_nl"}"
    gap
    printf '%s%s%s\n%s\n' "$color_bold$color_magenta" "$table_head" "$color_off" "$table_body"
    line_before='' file_gap=''
    gap
    warn_at_end
    [ -n "$steps_left$removed_left" ] || return 0

    set --
    [ -z "$steps_left" ] || set -- --steps "$steps_left"
    [ -z "$removed_left" ] || set -- "$@" --uninstall "$removed_left"
    [ -z "$data_left" ] || set -- "$@" --delete-data "$data_left"
    [ -z "$user" ] || set -- "$@" --user "$user"
    [ "$no_system_update" -eq 0 ] || set -- "$@" --no-system-update
    [ "$defaults" -eq 0 ] || set -- "$@" --defaults
    [ "$verbose" -eq 0 ] || set -- "$@" --verbose
    [ -z "$state_given_dir" ] || set -- "$@" --state-dir "$state_given_dir"
    [ "$state_off" -eq 0 ] || set -- "$@" --no-state-file
    block_start "$color_yellow" "Some steps are not done. To run only those, use this on $this_machine"
    block_command "curl -fsSL $base_url/setup-machine.sh | ${SUDO_USER:+sudo }$(command_text sh -s -- "$@")"
    printf 'It will run these steps, and no others:\n'
    {
        printf '%s\n' "$steps_left" | tr , '\n'
        printf '%s\n' "$removed_left" | tr , '\n' | sed 's/./uninstall &/'
    } | awk 'NF { print ++count ". " $0 }'
    block_end
}

# Empties what one run of steps leaves, so that the next one starts fresh.
run_reset() {
    picked='' removed='' jobs='' data_gone=''
    step_count=0 steps_ended=0
    results='' steps_left='' removed_left='' data_left='' steps_done=''
}

# After a run from the list, asks if the list must come again. Sets $answer to quit or menu.
ask_menu() {
    answer=quit
    [ -z "$steps_given$uninstall_given" ] && can_ask || return 0
    table_rows 'Choice' "$(printf '%s\n' Quit 'Back to the menu')"
    choose "What to do next" quit "$(printf '%s\n' "$table_body" | awk '{ print (NR == 1 ? "quit" : "menu") "\t" $0 }')" "$table_head"
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    state_left='Nothing was changed.'
    defaults=0
    steps_given='' uninstall_given='' data_given=''
    user_given='' user='' user_home='' user_shell='' login_names_before=''
    # The exit code of the last run of steps, once there was one.
    last_code=
    run_reset
    while [ $# -gt 0 ]; do
        case $1 in
            --steps) [ $# -ge 2 ] || fail "--steps needs a value."; steps_given=$steps_given,$2; shift 2 ;;
            --uninstall) [ $# -ge 2 ] || fail "--uninstall needs a value."; uninstall_given=$uninstall_given,$2; shift 2 ;;
            --delete-data) [ $# -ge 2 ] || fail "--delete-data needs a value."; data_given=$data_given,$2; shift 2 ;;
            --user) [ $# -ge 2 ] || fail "--user needs a value."; [ -n "$2" ] || fail "--user needs a user name."; user_given=$2 user=$2; shift 2 ;;
            --no-system-update) no_system_update=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    machine_packages "this script supports apt, dnf and pacman. None of them was found." apt-get dnf pacman
    machine_check "is this a machine that is no Proxmox host"
    if command -v pveversion >/dev/null 2>&1; then
        machine_failed "this is a Proxmox host. These scripts would close its dashboard and can restart it with all guests. Run this inside a container or VM."
    else
        machine_passed "this is not a Proxmox host."
    fi
    machine_end

    if [ -n "$steps_given" ]; then
        check check_steps "${steps_given#,}"
        picked=$(steps_in_order "$steps_given")
        case " $picked " in
            *' remote-desktop '*)
                find_desktops
                [ -n "$desktops_found" ] || fail "The step 'remote-desktop' cannot run here: $no_desktop" ;;
        esac
    fi
    if [ -n "$uninstall_given" ]; then
        check check_uninstall "${uninstall_given#,}"
        removed=$(steps_in_order "$uninstall_given")
        for step in $removed; do
            case " $picked " in *" $step "*) fail "The step '$step' is in --steps and in --uninstall. Use only one of them." ;; esac
        done
    fi
    if [ -n "$data_given" ]; then
        check check_data "${data_given#,}"
        data_gone=$(steps_in_order "$data_given")
        for step in $data_gone; do
            case " $removed " in *" $step "*) ;; *) fail "The step '$step' is in --delete-data, so it must be in --uninstall too." ;; esac
        done
    fi
    check_given check_user "$user"

    # Only the ticks are saved, and with --steps or --uninstall there are none.
    [ -n "$picked$removed" ] || save_read
    while :; do
        state_hook=status_stop
        status_start Questions "$(date +%s)"
        back_run questions 'user user_home user_shell login_names_before picked removed data_gone'
        run_steps
        last_code=0
        [ -z "$steps_left$removed_left" ] || last_code=1
        ask_menu
        [ "$answer" = menu ] || exit "$last_code"
        run_reset
        state_left='What the steps did before that stays.'
        # The machine is not the same anymore: look at it again, and tick what is set up now. The shell also remembers where a command was.
        once_count=0 save_lines='' save_from=''
        hash -r
    done
}

main "$@"
