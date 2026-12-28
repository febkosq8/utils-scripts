#!/bin/sh
# Turns on UFW. It blocks incoming traffic, except SSH and the ports you open, on the chosen network interfaces.
# https://github.com/febkosq8/utils-scripts
# Usage: curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/firewall.sh | sudo sh -s -- [--firewall-interface <interfaceName>] [--firewall-allow-ports <port>,<port>] [--firewall-forward-tailscale] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file]
# shellcheck disable=SC2034,SC2154 # The shared files read or set these.
set -eu

version='1.10.1'
title='Firewall setup'
repo='https://github.com/febkosq8/utils-scripts'
desc='Turns on UFW. It blocks incoming traffic, except SSH and the ports you open, on the chosen network interfaces.'
usage='firewall.sh [--firewall-interface <interfaceName>] [--firewall-allow-ports <port>,<port>] [--firewall-forward-tailscale] [--defaults] [--verbose] [--state-dir <pathToStateFolder>] [--no-state-file] [--help]'

# The name in the log lines and of the state file.
state_script='firewall'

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

# None is fine when $none_is_fine is set, as SSH then stays the way it is.
check_interfaces() {
    set -f
    [ -n "$1$none_is_fine" ] || echo "Choose at least one network interface. The option is --firewall-interface <interfaceName>."
    for interface in $1; do
        if [ "$interface" = tailscale0 ] && [ "$has_tailscale" -eq 1 ]; then continue; fi
        ip link show dev "$interface" >/dev/null 2>&1 && continue
        printf "Network interface '%s' does not exist. List them with: ip -br link\n" "$interface"
        return 0
    done
}

check_more_ports() {
    [ -z "$1" ] || check_ports "$1"
}

# Usage: ssh_rows PORT... Reads the output of "ufw show added", and prints the rows of ufw_rows with two changes. A rule that names no
# port, such as "allow in on tailscale0", counts as one for the first PORT. A deny or reject rule is a row too, with the note closes and
# the rule itself in one more column.
# shortcut: UFW prints a rule for ::/0 as one for everyone, so it counts as that. Read /etc/ufw/user6.rules if someone needs the difference.
ssh_rows() {
    awk -v port="$1" '
        !/^ufw (allow|limit|deny|reject) / || $3 == "out" { print; next }
        {
            note = ""
            at = index($0, " comment \047")
            if (at) { note = substr($0, at); $0 = substr($0, 1, at - 1) }
            own = substr($0, 5)
            sub(/ log(-all)? /, " ")
            sub(/ log(-all)?$/, "")
            if (/ (on|from|to) / && !/ (port|app) / && (!/ proto / || / proto tcp/)) {
                if (match($0, / to [^ ]+/)) $0 = substr($0, 1, RSTART + RLENGTH - 1) " port " port substr($0, RSTART + RLENGTH)
                else $0 = $0 " to any port " port
            }
            # The note of a rule by hand ends with a quote, so it is never the same as this one.
            if (sub(/^ufw (deny|reject) /, "ufw allow ")) note = " comment \047closes\t" own
            print $0 note
        }' | ufw_rows "$@"
}

# Reads the output of "ufw show added". Prints the interfaces where a rule of this script opens SSH, and those where any rule
# allows $ssh_ports from everywhere. A rule for some addresses only does not count, as a tick opens SSH for all. One for lo opens nothing.
open_interfaces() {
    # The ports are numbers, one on each line, so splitting them is safe.
    # shellcheck disable=SC2086
    ssh_rows $ssh_ports | awk -F '\t' -v mark="$fus_mark" '
        $3 !~ /^(-|lo)$/ && $5 != "closes" && (index($5, mark "SSH over ") == 1 || $4 == "all") && !seen[$3]++ { print $3 }'
}

# Reads the output of "ufw show added". Prints <interface>:all or <interface>:some for each rule without our mark that lets SSH in.
# The interface is - for a rule that counts on all of them. Rules behind one that closes SSH there do nothing.
hand_ssh_rules() {
    # shellcheck disable=SC2086
    ssh_rows $ssh_ports | awk -F '\t' -v mark="$fus_mark" '
        $4 == "-" || $3 == "lo" || closed[$3] { next }
        $5 == "closes" { if ($4 != "all") next; if ($3 == "-") exit; closed[$3] = 1; next }
        index($5, mark) != 1 { print $3 ":" $4 }'
}

# Usage: limited_on INTERFACE. Succeeds when your own rule lets only some addresses in over SSH there.
limited_on() {
    case " $ssh_by_hand " in *" $1:some "*|*' -:some '*) return 0 ;; esac
    return 1
}

# Usage: login_works CLIENT HERE PORT INTERFACE. Reads the output of "ufw show added". Succeeds when those rules let CLIENT log in
# at the address HERE. As in UFW, the first rule that fits counts. If that one closes it, it is printed. With the word any for both
# addresses, only a rule for everyone fits.
# shortcut: a range of IPv6 addresses is not compared. One that lets in never fits, and one that closes always fits an IPv6 login, also
# behind another rule, as UFW prints the rules for IPv6 last. Compare those too if someone needs it.
login_works() {
    ssh_rows "$3" | awk -F '\t' -v client="$1" -v here="$2" -v on="$4" '
        function number(address,    part) {
            return split(address, part, ".") == 4 ? ((part[1] * 256 + part[2]) * 256 + part[3]) * 256 + part[4] : -1
        }
        function fits(range, address,    part, size) {
            if (range == "" || range == "any" || range == address) return 1
            if (split(range, part, "/") != 2 || part[2] !~ /^[0-9]+$/ || number(part[1]) < 0 || number(address) < 0) return 0
            size = 2 ^ (32 - part[2])
            return int(number(part[1]) / size) == int(number(address) / size)
        }
        function may_fit(range, address) { return range ~ /:.*\// || fits(range, address) }
        $4 == "-" || ($3 != "-" && $3 != on) { next }
        {
            from = to = ""
            count = split($1, word, " ")
            for (i = 1; i < count; i++) { if (word[i] == "from") from = word[i + 1]; if (word[i] == "to") to = word[i + 1] }
            if (client ~ /:/ && $5 == "closes" && (from to) ~ /:/ && may_fit(from, client) && may_fit(to, here)) { works = 0; rule = $6; exit }
            if (!done && fits(from, client) && fits(to, here)) { done = 1; works = $5 != "closes"; rule = $6 }
        }
        END { if (!works && rule != "") print rule; exit !works }'
}

# Prints the firewall rules of this machine, also those that are not from UFW.
all_rules() {
    {
        ! command -v iptables-save >/dev/null 2>&1 || iptables-save
        ! command -v ip6tables-save >/dev/null 2>&1 || ip6tables-save
        ! command -v nft >/dev/null 2>&1 || nft list ruleset
    } 2>/dev/null
}

# Prints the SSH logins that are open now: the address of the client, the address here, the port and the interface.
# One over Tailscale is left out when Tailscale has its own firewall rules, as those let it in before UFW looks at it. A login on a port
# that is not in $ssh_ports counts when it is from sshd and that port still listens, as it can come from ssh.socket.
ssh_logins() {
    listening=$(ss -Hltnu 2>/dev/null | awk '$1 == "tcp" { sub(/.*:/, "", $5); print $5 }')
    tailscale_rules=$(all_rules | grep -c 'ts-input') || :
    ss -Htnp state established 2>/dev/null | awk '
        function clean(address) {
            sub(/:[^:]*$/, "", address)
            gsub(/\[|\]/, "", address)
            sub(/%.*/, "", address)
            sub(/^::ffff:/, "", address)
            return address
        }
        NF >= 4 { port = $3; sub(/.*:/, "", port); print clean($4), clean($3), port, (/"sshd/ ? "sshd" : "-") }' | sort -u |
        while read -r client here port program; do
            printf '%s\n' "$ssh_ports" | grep -qxF -- "$port" ||
                { [ "$program" = sshd ] && printf '%s\n' "$listening" | grep -qxF -- "$port"; } || continue
            interface=$(interfaces_list |
                awk -v here="$here" '{ for (i = 3; i <= NF; i++) { split($i, part, "/"); if (part[1] == here) { print $1; exit } } }')
            [ "$interface" != tailscale0 ] || [ "$tailscale_rules" -eq 0 ] || continue
            [ -z "$interface" ] || printf '%s %s %s %s\n' "$client" "$here" "$port" "$interface"
        done
}

# Sets $rules_now, $ufw_on, $in_now and $out_now. The last two are allow, deny, reject or empty. $blocks_now is 1 when UFW blocks
# incoming traffic now. Without that, every program that listens can be reached.
ufw_read() {
    rules_now='' ufw_on=0 in_now='' out_now='' blocks_now=0
    command -v ufw >/dev/null 2>&1 || { debug "UFW is not installed yet, so it has no rules."; return 0; }
    show_read ufw show added
    rules_now=$(LC_ALL=C ufw show added)
    debug "UFW rules now: '$(printf '%s\n' "$rules_now" | grep -c '^ufw ')'."
    show_read ufw status verbose
    # UFW can answer in the language of the system, so this asks for English.
    ufw_text=$(LC_ALL=C ufw status verbose) || ufw_text=
    case $ufw_text in
        *'Status: active'*)
            ufw_on=1
            in_now=$(printf '%s\n' "$ufw_text" | sed -n 's/^Default:.* \([a-z]*\) (incoming).*/\1/p')
            out_now=$(printf '%s\n' "$ufw_text" | sed -n 's/^Default:.* \([a-z]*\) (outgoing).*/\1/p')
            case $in_now in deny|reject) blocks_now=1 ;; esac ;;
        *)
            if [ -r /etc/default/ufw ]; then
                in_now=$(ufw_policy INPUT)
                out_now=$(ufw_policy OUTPUT)
            fi ;;
    esac
    debug "UFW is on: '$ufw_on'. Default for incoming: $(quoted "$in_now"). For outgoing: $(quoted "$out_now")."
}

# Usage: ufw_policy INPUT|OUTPUT. The default that UFW uses once it is on.
ufw_policy() {
    sed -n "s/^DEFAULT_$1_POLICY=\"\{0,1\}\([A-Z]*\).*/\1/p" /etc/default/ufw | tail -n 1 | sed 's/ACCEPT/allow/; s/DROP/deny/; s/REJECT/reject/'
}

# The UFW package of Fedora and EPEL is marked as on, while it is off. UFW then tries to load each new rule at once, and fails. So this
# marks it as off until the end. It only does that when UFW itself says that it is off, never when it is on or cannot tell.
ufw_unmark() {
    grep -Eiqs '^ENABLED="?yes"?' /etc/ufw/ufw.conf || return 0
    show_read ufw status
    case $(LC_ALL=C ufw status) in
        *'Status: inactive'*) ;;
        *) return 0 ;;
    esac
    log "UFW is marked as on, but it is off. Marking it as off, so that rules can be added. It turns on at the end."
    run ufw disable
}

# Reads lines, and prints them on one line, each in single quotes and with a comma between them.
quoted_list() {
    awk '{ printf "%s\047%s\047", (NR > 1 ? ", " : ""), $0 } END { print "" }'
}

# Prints a firewall rule that is outside of UFW and not from Docker, Fail2Ban or Tailscale, or nothing.
own_rule() {
    all_rules | awk '
        function known(text) { return text ~ /DOCKER|docker|f2b-|ts-(input|forward|postrouting)|tailscale|ufw|br-[0-9a-f]+/ }
        $1 == "table" { skip_table = known($0); next }
        $1 == "chain" { skip_chain = known($2); inside = 1; next }
        $1 == "}" { inside = 0; next }
        found || known($0) { next }
        # Docker makes these for a container that calls its own open port.
        $2 == "POSTROUTING" && $3 == "-s" && $5 == "-d" && $4 == $6 { next }
        $1 == "ip" && $2 == "saddr" && $4 == "ip" && $5 == "daddr" && $3 == $6 { next }
        $1 == "-A" || (inside && !skip_table && !skip_chain && NF && $1 !~ /^(type|policy|comment|#)/) {
            sub(/^[ \t]+/, "")
            print
            found = 1
        }'
}

# Usage: closed_programs RULES. Prints each port where a program listens and that RULES and $ssh_ports do not open, such as
# 8080/tcp (nginx). Left out is what stays open: only for this machine, from Docker or Tailscale, and what UFW lets in by itself.
closed_programs() {
    ss -Hltnup 2>/dev/null | awk '
        NF < 6 || $5 ~ /^127\.|^\[::1\]|%lo:/ || /"(tailscaled|docker-proxy)"/ { next }
        {
            port = $5
            sub(/.*:/, "", port)
            if ($1 == "udp" && port ~ /^(68|546|1900|5353)$/) next
            program = match($0, /"[^"]*"/) ? " (" substr($0, RSTART + 1, RLENGTH - 2) ")" : ""
            if (!seen[port, $1]++) print port, $1 program
        }' | sort -n | while read -r port program; do
            proto=${program%% *}
            rules=$1
            if [ "$proto" = udp ]; then
                # ufw_rows only looks at TCP, so the two change places.
                rules=$(printf '%s\n' "$1" | sed 's/tcp/OTHER/g; s/udp/tcp/g; s/OTHER/udp/g')
            elif printf '%s\n' "$ssh_ports" | grep -qxF -- "$port"; then
                continue
            fi
            case $(printf '%s\n' "$rules" | ufw_rows "$port" | awk -F '\t' '$4 != "-" && !found++ { print $4 }') in
                all|some) continue ;;
            esac
            printf '%s/%s\n' "$port" "$program"
        done
}

# Usage: rules_after KEPT NEW. Prints the rules of $rules_now that stay, in their order, and then those of the list NEW. KEPT has the
# notes of our rules that stay, one on each line.
rules_after() {
    printf '%s\n' "$1" '---' "$rules_now" | awk -v mark=" comment \047$fus_mark" '
        $0 == "---" && !old { old = 1; next }
        !old { kept[mark $0 "\047"] = 1; next }
        /^ufw / && ((!index($0, mark "SSH over ") && !index($0, mark "Extra port ")) || substr($0, index($0, mark)) in kept)'
    for new in $2; do printf 'ufw %s\n' "$(rule_of "$new")"; done
}

# Usage: rule_of PORT/PROTO:INTERFACE. Prints the rule that opens this port there, as UFW prints it.
rule_of() {
    rule_proto=${1#*/}
    printf 'allow in on %s to any port %s proto %s\n' "${1#*:}" "${1%%/*}" "${rule_proto%%:*}"
}

# Usage: ssh_stays INTERFACE. Succeeds when SSH there stays as it is: UFW is on, and it was open there already. Not when all SSH rules
# of this script there are for a port that SSH does not use now, as SSH was moved then.
ssh_stays() {
    [ "$blocks_now" -eq 1 ] && [ -z "$interfaces_given" ] || return 1
    case " $suggested " in *" $1 "*) ;; *) return 1 ;; esac
    old_ports=$(printf '%s\n' "$rules_now" | sed -n "s/.* comment '${fus_mark}SSH over $1 on port \([0-9]*\)'\$/\1/p")
    [ -z "$old_ports" ] || printf '%s\n' "$old_ports" | grep -qxF "$ssh_ports"
}

# Usage: port_marked PORT/PROTO INTERFACE. Succeeds when an earlier run opened this extra port there.
port_marked() {
    printf '%s\n' "$rules_now" | grep -qF -- " comment '${fus_mark}Extra port $1 over $2'"
}

# Usage: rule_interfaces NOTE. Prints the interfaces that are there now, from the rules of this script whose note is NOTE and an interface.
rule_interfaces() {
    printf '%s\n' "$rules_now" | sed -n "s/.* comment '$fus_mark$1\([^ ]*\)'\$/\1/p" | awk '!seen[$0]++' | there_now
}

# Reads interfaces, and prints those that this machine has.
there_now() {
    while read -r interface; do [ -n "$(check_interfaces "$interface")" ] || printf '%s\n' "$interface"; done
}

# Ends the script after a no, before anything was changed.
stop_here() {
    log "The firewall was not changed."
    state_no=1
    exit 1
}

# Sets $suggested to the interfaces that start ticked. Those are the ones that are open now, so Enter and --defaults open nothing new.
# SSH as you use it now stays open: while UFW does not block yet, the interface of a login of now is added, unless your own rule there
# is for some addresses only.
suggest_interfaces() {
    suggested=$earlier
    [ "$blocks_now" -eq 0 ] || { debug "Suggested: only the interfaces that are open now, as UFW is on."; return 0; }
    if [ -n "$earlier" ]; then
        debug "Suggested: the interfaces that are open now."
        # The rules are not in use yet, so SSH still works on the main network. Tailscale alone would close it there.
        if [ "$earlier" = tailscale0 ] && [ -n "$default_interface" ] && ! limited_on "$default_interface"; then
            suggested="$default_interface tailscale0"
            debug "UFW does not block yet, so the default interface is suggested too."
        fi
    else
        case " $ssh_by_hand " in
            '  '|*' -:all '*)
                suggested=$default_interface
                [ "$has_tailscale" -eq 0 ] || [ -z "$default_interface" ] || suggested="$suggested tailscale0"
                debug "Suggested: the default interface, and Tailscale if it is there." ;;
            *) debug "Suggested: no interface, as your own rules let SSH in for some addresses only." ;;
        esac
    fi
    while read -r client here port interface; do
        case " $suggested " in *" $interface "*) continue ;; esac
        [ -n "$interface" ] && ! limited_on "$interface" || continue
        ! printf '%s\n' "$rules_now" | login_works "$client" "$here" "$port" "$interface" >/dev/null || continue
        suggested="$suggested${suggested:+ }$interface"
        debug "Suggested too: '$interface', as someone is logged in over it."
    done <<EOF
$logins
EOF
}

# Stops when SSH would be closed on a chosen interface, or for someone who is logged in now. When UFW blocks already, it warns or asks.
keep_login() {
    for interface in $interfaces; do
        for port in $ssh_ports; do
            closing=$(printf '%s\n' "$rules_then" | login_works any any "$port" "$interface") || continue
            break
        done
        [ -n "$closing" ] || continue
        rule=$closing
        closing="Your own UFW rule '$rule' closes SSH on '$interface'."
        [ "$blocks_now" -eq 1 ] || fail "$closing Remove it first: sudo ufw delete $rule. The firewall was not changed."
        warn "$closing It stays as it is."
    done
    closing=
    while read -r client here port interface; do
        [ -n "$interface" ] || continue
        # What does not work by these rules now gets in another way, so it is not closed by this run.
        [ "$blocks_now" -eq 0 ] || printf '%s\n' "$rules_now" | login_works "$client" "$here" "$port" "$interface" >/dev/null || continue
        ! rule=$(printf '%s\n' "$rules_then" | login_works "$client" "$here" "$port" "$interface") || continue
        closing="$closing${closing:+, }'$client' over '$interface' on port '$port'"
        if [ -n "$rule" ]; then
            advice="Your own UFW rule '$rule' closes it. Remove it first: sudo ufw delete $rule."
        elif printf '%s\n' "$ssh_ports" | grep -qxF -- "$port"; then
            advice="To open SSH for everyone there, use --firewall-interface $interface."
        else
            advice="To open that port for everyone there, use --firewall-allow-ports $port."
        fi
    done <<EOF
$logins
EOF
    [ -n "$closing" ] || return 0
    closing="These SSH logins of now would not work again: $closing."
    if [ "$blocks_now" -eq 0 ]; then
        fail "$closing $advice The firewall was not changed."
    elif can_ask; then
        closing_show
        ask_show=closing_show
        # An earlier yes only counts for the same logins.
        ask_about=$closing
        ask_yes "Close SSH for them? This can lock you out" n
        [ -z "$back" ] || return 0
        [ "$answer" -eq 1 ] || stop_here
    elif [ -n "$interfaces_given" ]; then
        warn "$closing"
    else
        fail "$closing $advice The firewall was not changed."
    fi
}

closing_show() {
    warn "$closing"
}

# Says what turning on UFW changes.
turn_on_show() {
    if [ "$ufw_on" -eq 0 ]; then
        [ -z "$own" ] ||
            warn "This machine has firewall rules outside of UFW, such as '$own'. They stay, and can clash with UFW. Check them with: sudo nft list ruleset"
        [ "$rules_count" -eq 0 ] || warn "UFW is off, but it has rules: '$rules_count'. They count as soon as it is on."
    fi
    [ -z "$programs" ] || warn "Programs listen on these ports, which UFW will close: $programs. To keep one open, use --firewall-allow-ports."
}

# Says what turning on UFW changes, and asks first when a person is there. Nothing to do when UFW blocks already.
check_turn_on() {
    [ "$blocks_now" -eq 0 ] || return 0
    show_read ss -Hltnup
    programs=$(closed_programs "$rules_then" | quoted_list)
    rules_count=$(printf '%s\n' "$rules_now" | grep -c '^ufw ') || :
    [ "$ufw_on" -eq 1 ] || own=$(own_rule)
    turn_on_show
    if [ -z "$programs" ] && { [ "$ufw_on" -eq 1 ] || [ "$rules_count" -eq 0 ]; }; then
        debug "No program loses its port, so this is not asked."
        return 0
    fi
    # Enter closes no port that is in use.
    turn_on=y
    [ -z "$programs" ] || turn_on=n
    can_ask || return 0
    ask_show=turn_on_show
    # An earlier yes only counts for the same programs.
    ask_about=$programs
    ask_yes "Turn on UFW, so that it blocks all other incoming traffic?" "$turn_on"
    [ -z "$back" ] || return 0
    [ "$answer" -eq 1 ] || stop_here
}

# Sets $needless to why Tailscale devices need no allow rule, or empties it when they do. $rule_user then says what needs the rule.
# NetfilterMode is 2 when Tailscale's own firewall rules are on, 1 when they are there but not in use (nodivert), and 0 when they are off.
forward_needless() {
    needless='' rule_user=
    case $tailscale_prefs in
        *'"NetfilterMode":2'*) needless="Tailscale's own firewall rules are on, and let its traffic through." ;;
        *'"NetfilterMode":'[01]*)
            shared_ranges=$(printf '%s\n' "$tailscale_prefs" | sed -n 's/.*"AdvertiseRoutes":\[\([^]]*\)\].*/\1/p' | tr -d '"' | tr , '\n')
            # An exit node shares these two.
            shared_networks=$(printf '%s\n' "$shared_ranges" | grep -vx -e '0\.0\.0\.0/0' -e '::/0') || :
            if [ -z "$shared_ranges" ]; then
                needless="this device shares no network and is no exit node."
            elif [ -z "$shared_networks" ]; then
                rule_user="the exit node needs it"
            elif [ "$shared_networks" = "$shared_ranges" ]; then
                rule_user="sharing networks needs it"
            else
                rule_user="sharing networks and the exit node need it"
            fi ;;
        *) needless="the Tailscale settings cannot be read. To add the rule, use --firewall-forward-tailscale." ;;
    esac
}

# Asks for all that no option gave, and then plans the rules, as the last questions are about those.
questions() {
    if [ -z "$interfaces_given" ]; then
        # SSH needs at least one, so with a single interface there is no choice, unless your own rule limits it.
        [ -z "$suggested" ] || interfaces=$(only_one "$(printf '%s\n' "$entries" | cut -f 1)")
        if [ -n "$interfaces" ]; then
            check check_interfaces "$interfaces"
            log "SSH is allowed on '$interfaces', the only network interface."
        else
            table_rows 'Interface|State|Addresses' "$entries"
            tick "Network interfaces to allow SSH on" "$suggested" "$table_body" check_interfaces "$table_head"
            interfaces=$answer
        fi
        [ -n "$interfaces" ] || log "SSH stays as it is, and opens for nobody else."
    else
        from_flag "Network interfaces to allow SSH on" --firewall-interface "${interfaces# }"
    fi
    # What an earlier run opened is the default, so neither Enter nor --defaults closes anything by surprise.
    open_now=$(printf '%s\n' "$rules_now" | sed -n "s/.* comment '${fus_mark}Extra port \([^ ]*\) over .*/\1/p" | sed 's#/tcp$##' | awk '!seen[$0]++' | paste -sd , -)
    if [ -z "$open_ports" ]; then
        ask_kept "Ports to open next to SSH, separated by commas, such as 80,443 or 51820/udp" "$open_now" check_more_ports
        [ -z "$back" ] || return 0
        open_ports=$answer
    else
        from_flag "Ports to open next to SSH" --firewall-allow-ports "$open_ports"
    fi
    port_interfaces=${interfaces:-$default_interface}
    [ -n "$port_interfaces" ] || [ -z "$open_ports" ] || [ "$open_ports" = "$open_now" ] ||
        fail "There is no main network to open ports on. Choose one with --firewall-interface <interfaceName>."
    # The forward rules of now. With a yes that only keeps them, no other rule is added, as that could open more.
    forward_old=
    if [ -z "$forward" ]; then
        forward=0
        forward_marked=$(rule_interfaces 'Forward Tailscale to ')
        forward_now=n
        if [ -n "$forward_marked" ] || printf '%s\n' "$hand_rules" | grep -Eq '^route (allow|limit) in on tailscale0( |$)'; then
            forward_now=y
            debug "Rules of now let Tailscale devices reach another network, so yes is the default."
        fi
        # Tailscale traffic can only be passed on when there is a main network.
        if [ "$has_tailscale" -eq 1 ] && [ "$forward_now$default_interface" != n ]; then
            [ "$forward_now" = n ] || forward_old=1
            forward_needless
            if [ -n "$needless" ]; then
                log "Not asked about an allow rule for Tailscale devices: $needless"
                # A rule that is there stays.
                forward=${forward_old:-0}
            else
                ask_yes "Add an allow rule to let Tailscale devices through the firewall? Tailscale's own rules are off, so $rule_user" "$forward_now"
                [ -z "$back" ] || return 0
                forward=$answer
            fi
        else
            debug "Not asked about Tailscale devices and the main network, as that needs both Tailscale and a default route."
        fi
    else
        from_flag "Allow rule that lets Tailscale devices through the firewall" --firewall-forward-tailscale yes
    fi
    debug "Interfaces: $(quoted "${interfaces# }"). Open ports: ${open_ports:-$none_text}. Forward Tailscale: $forward."

    # What to add, as <port>/<protocol>:<interface>, and the notes of our rules that stay.
    ssh_new=
    ssh_kept=
    for interface in $interfaces; do
        stays=0
        ! ssh_stays "$interface" || { stays=1; debug "SSH on '$interface' stays as it is."; }
        for port in $ssh_ports; do
            # An extra port of an earlier run that SSH uses now gets the note of an SSH rule. Without that, its rule would go.
            if [ "$stays" -eq 0 ] || port_marked "$port/tcp" "$interface"; then ssh_new="$ssh_new $port/tcp:$interface"; fi
            ssh_kept="$ssh_kept
SSH over $interface on port $port"
        done
    done
    port_new=
    port_kept=
    open_already=$(printf '%s\n' "$open_ports" | tr , '\n' | grep -xF "$ssh_ports") || :
    [ -z "$open_already" ] || debug "Extra port $(quoted "$open_already") gets no rule of its own, as SSH uses it."
    # Each port once. A TCP port that SSH uses is open already.
    for open_port in $(printf '%s\n' "$open_ports" | tr , '\n' | awk '!seen[$0]++' | grep -vxF "$ssh_ports"); do
        port=${open_port%/udp}
        proto=tcp
        [ "$port" = "$open_port" ] || proto=udp
        for interface in $port_interfaces; do
            # Unchanged ports open nowhere new, only on an interface that was ticked just now.
            if [ "$open_ports" = "$open_now" ] && ! port_marked "$port/$proto" "$interface"; then
                case " $suggested ::$interfaces " in
                    *" $interface "*::*|*::' ')
                        debug "Port '$port/$proto' is not open on '$interface' by a rule of this script, and stays like that."
                        continue ;;
                esac
            fi
            port_new="$port_new $port/$proto:$interface"
            port_kept="$port_kept
Extra port $port/$proto over $interface"
        done
        for interface in $ports_only; do
            port_kept="$port_kept
Extra port $port/$proto over $interface"
        done
    done
    rules_then=$(rules_after "$ssh_kept$port_kept" "$ssh_new$port_new")
    keep_login
    [ -z "$back" ] || return 0
    check_turn_on
}

main() {
    load_shared common.sh questions.sh
    state_start "$@"
    defaults=0
    interfaces=
    open_ports=
    forward=
    # Your own rules that let SSH in, see hand_ssh_rules.
    ssh_by_hand=
    none_is_fine=
    while [ $# -gt 0 ]; do
        case $1 in
            --firewall-interface) [ $# -ge 2 ] || fail "--firewall-interface needs a value."; interfaces="$interfaces ${2%%@*}"; shift 2 ;;
            --firewall-allow-ports) [ $# -ge 2 ] || fail "--firewall-allow-ports needs a value."; open_ports=$2; shift 2 ;;
            --firewall-forward-tailscale) forward=1; shift ;;
            --defaults) defaults=1; shift ;;
            --verbose) verbose=1; shift ;;
            --state-dir) shift 2 ;;
            --no-state-file) shift ;;
            *) fail "Unknown option: '$1'. Usage: $usage" ;;
        esac
    done

    machine_start
    machine_root
    if [ "$machine_ok" -eq 1 ]; then
        machine_sshd
        machine_check "is firewalld off"
        if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --quiet --state 2>/dev/null; then
            machine_failed "firewalld is already running. Two firewalls clash. To use UFW instead, run: sudo systemctl disable --now firewalld"
        else
            machine_passed "firewalld is not running."
        fi
        machine_installs ufw UFW
    fi
    machine_end

    show_read ip route show default
    default_interface=$(ip route show default | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }')
    default_interface=${default_interface%%@*}
    has_tailscale=0
    # An installed Tailscale counts too. Its interface can come later, and a UFW rule for one that is not there yet is fine.
    if command -v tailscale >/dev/null 2>&1 || ip link show dev tailscale0 >/dev/null 2>&1; then has_tailscale=1; fi
    debug "Default interface: ${default_interface:-$none_text}. Tailscale found: $has_tailscale."

    check_given check_interfaces "${interfaces# }"
    check_given check_ports "$open_ports"
    if [ "$forward" = 1 ]; then
        [ "$has_tailscale" -eq 1 ] || fail "--firewall-forward-tailscale needs Tailscale. Run tailscale.sh first."
        [ -n "$default_interface" ] || fail "--firewall-forward-tailscale needs a default route."
    fi

    # Read the ports from SSH itself, so the running SSH port is always allowed.
    run mkdir -p /run/sshd
    show_read sshd -T
    ssh_ports=$(sshd -T | awk 'tolower($1) == "port" { print $2 }' | sort -u)
    [ -n "$ssh_ports" ] || fail "Could not read the SSH port. The firewall was not changed."
    debug "SSH ports: $(printf "%s\n" "$ssh_ports" | paste -sd, -)."

    ufw_read
    hand_rules=$(printf '%s\n' "$rules_now" | ufw_rows | awk -F '\t' -v mark="$fus_mark" 'index($5, mark) != 1 { print $2 }')
    [ -z "$hand_rules" ] ||
        log "UFW rules of your own: '$(printf '%s\n' "$hand_rules" | grep -c .)'. They all stay: $(printf '%s\n' "$hand_rules" | quoted_list)."
    logins=$(ssh_logins)
    debug "SSH logins of now, as client, address here, port and interface: $(quoted "$logins")."

    interfaces_given=$interfaces
    # Interfaces that only have extra ports of an earlier run, while SSH is open in another way. Their ports are kept.
    ports_only=
    suggested=
    if [ -z "$interfaces" ]; then
        entries=$(interface_rows)
        if [ "$has_tailscale" -eq 1 ]; then
            printf '%s\n' "$entries" | grep -q '^tailscale0[[:space:]]' || entries="$entries
$(printf 'tailscale0\tNot connected\t-')"
        fi
        # A rule for an interface that is gone does nothing now, so it does not count.
        earlier=$(printf '%s\n' "$rules_now" | open_interfaces | there_now | paste -sd ' ' -)
        ssh_by_hand=$(printf '%s\n' "$rules_now" | hand_ssh_rules | while IFS=: read -r interface who; do
            [ "$interface" != - ] && [ -n "$(check_interfaces "$interface")" ] || printf '%s:%s\n' "$interface" "$who"
        done | paste -sd ' ' -)
        ports_only=$(rule_interfaces 'Extra port [^ ]* over ' | while read -r interface; do
            case " $earlier " in *" $interface "*) ;; *) printf '%s\n' "$interface" ;; esac
        done | paste -sd ' ' -)
        none_is_fine=$ssh_by_hand
        if [ -z "$earlier$ssh_by_hand" ]; then
            if [ "$blocks_now" -eq 1 ]; then
                none_is_fine=1
                warn "UFW is on, and no rule lets SSH in. It stays like that, unless you choose an interface."
            else
                # Those are where it was open.
                earlier=$ports_only ports_only=
            fi
        fi
        debug "Interfaces that are open for SSH now: $(quoted "$earlier"). Your own rules for SSH: $(quoted "$ssh_by_hand"). Only extra ports: $(quoted "$ports_only")."
        case "$ssh_by_hand " in
            *':some '*) log "Your own rule lets only some addresses in over SSH. A ticked interface lets everyone on it try." ;;
        esac
        suggest_interfaces
    fi
    tailscale_prefs=
    if [ "$has_tailscale" -eq 1 ] && [ -z "$forward" ]; then
        show_read tailscale debug prefs
        tailscale_prefs=$(tailscale debug prefs 2>/dev/null | tr -d ' \t\n') || tailscale_prefs=
    fi
    back_run questions 'interfaces open_ports forward'

    # 1 when all rules that are there after the install come from the package. Rules can stay behind when UFW is removed.
    package_rules=0
    if ! command -v ufw >/dev/null 2>&1; then
        log "Installing UFW."
        [ -e /etc/ufw/user.rules ] || package_rules=1
        enable_epel
        install_packages ufw
    fi
    ufw_unmark

    # New rules go in before old ones go out, so SSH stays open the whole time.
    for new in $ssh_new; do
        log "Allowing SSH on '${new#*:}', port '${new%%/*}'."
        add_rule "$(rule_of "$new")" "SSH over ${new#*:} on port ${new%%/*}"
    done
    if [ "$package_rules" -eq 1 ] && [ -n "$ssh_new" ] && LC_ALL=C ufw show added | grep -qxF 'ufw allow SSH'; then
        log "Removing the rule 'allow SSH' of the UFW package, as it opens SSH on every network interface."
        run ufw delete allow SSH
    fi
    for new in $port_new; do
        log "Opening port '${new%%:*}' on '${new#*:}'."
        add_rule "$(rule_of "$new")" "Extra port ${new%%:*} over ${new#*:}"
    done
    forward_kept=
    if [ "$forward$forward_old" = 11 ]; then
        log "Tailscale devices reach the same networks as before."
        forward_kept=$(printf '%s\n' "$forward_marked" | sed 's/^/Forward Tailscale to /')
    elif [ "$forward" -eq 1 ]; then
        log "Allowing traffic from Tailscale to '$default_interface'."
        add_rule "route allow in on tailscale0 out on $default_interface" "Forward Tailscale to $default_interface"
        forward_kept="Forward Tailscale to $default_interface"
    fi
    remove_old_rules 'SSH over ' "$ssh_kept"
    remove_old_rules 'Extra port ' "$port_kept"
    remove_old_rules 'Forward Tailscale to ' "$forward_kept"

    service_state ufw before
    run ufw default deny incoming
    case $in_now in ''|deny) ;; *) warn "The default for incoming traffic was '$in_now'. It is 'deny' now." ;; esac
    case $out_now in
        deny|reject) log "The default for outgoing traffic stays at '$out_now'." ;;
        *) run ufw default allow outgoing ;;
    esac
    run ufw --force enable
    run systemctl enable --quiet ufw.service
    service_state ufw after
    show_read ufw status verbose
    ufw status verbose
    warn_session "Keep this session open and test SSH from a new terminal."
}

main "$@"
