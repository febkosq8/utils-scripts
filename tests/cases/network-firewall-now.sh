#!/bin/bash
# Test cases: what is set on the machine now is the default of firewall.sh, tailscale.sh and remote-desktop.sh.
# See the section Tests in AGENTS.md for how to write a case.

# Usage: add_firewall_rule RULE [NOTE]. Adds a rule to the ones that the fake UFW has, in the form of "ufw show added".
add_firewall_rule() {
    printf '%s\n' "ufw $1${2:+ comment '$2'}" >> "$test_folder/flag.firewall-rules"
}

# Usage: firewall_changes RUN. Prints every rule that a run adds or deletes, in order and without its note.
firewall_changes() {
    sed -n -E -e 's/ comment .*//' -e 's/^ufw ((route )?(allow|limit|delete) .*)/\1/p' "$runs/$1/calls"
}

# Usage: ufw_defaults IN OUT. UFW is on, with these defaults for incoming and outgoing traffic.
ufw_defaults() {
    fake ufw '
        echo "ufw $*" >> "$TEST_FOLDER/calls"
        [ "$*" != "show added" ] || cat "$TEST_FOLDER/flag.firewall-rules" 2>/dev/null
        [ "$1" != status ] || printf "Status: active\nDefault: '"$1"' (incoming), '"$2"' (outgoing), disabled (routed)\n"'
}

# Usage: fake_sockets LOGIN_CLIENT [LISTENER...]. LOGIN_CLIENT is logged in over SSH on eth0, or empty for nobody.
# A LISTENER is a line of ss.
fake_sockets() {
    printf '%s\n' "${1:+0 0 10.0.0.5:22 $1:50000}" > "$test_folder/flag.logins"
    shift
    printf '%s\n' "$@" > "$test_folder/flag.listeners"
    fake ss 'case $* in *established*) cat "$TEST_FOLDER/flag.logins" ;; *) cat "$TEST_FOLDER/flag.listeners" ;; esac'
}

limited_rule='allow from 192.0.2.0/24 to any port 22 proto tcp'
web_listener='tcp LISTEN 0 511 0.0.0.0:8080 0.0.0.0:* users:(("nginx",pid=7,fd=6))'

#@ firewall
reset_system
touch "$test_folder/flag.firewall-on"
add_firewall_rule "$limited_rule"
add_firewall_rule 'allow in on eth0 to any port 80 proto tcp' 'fus: Extra port 80/tcp over eth0'

test_case "firewall: an SSH rule for some addresses stays the only one"
run_script limited-defaults firewall.sh --defaults
check limited-defaults "exit code 0" has_exit_code 0
check limited-defaults "nothing opens or closes with --defaults" equals "allow in on eth0 to any port 80 proto tcp" \
    "$(firewall_changes limited-defaults)"
answer_script limited-enter firewall.sh '|'
check limited-enter "exit code 0" has_exit_code 0
check limited-enter "nor with Enter" equals "allow in on eth0 to any port 80 proto tcp" "$(firewall_changes limited-enter)"

test_case "firewall: a tick opens SSH for everyone next to it"
answer_script limited-ticked firewall.sh ' |'
check limited-ticked "SSH opens on eth0" called_like "^ufw allow in on eth0 to any port 22 "

#@ firewall
reset_system
add_firewall_rule "$limited_rule"

test_case "firewall: UFW off, a login that your own rule does not cover is never closed in silence"
fake_sockets 198.51.100.7
run_script not-covered firewall.sh --defaults
check not-covered "exit code 1" has_exit_code 1
check not-covered "the error names the login and the option" shows "ERROR.*'198\.51\.100\.7' over 'eth0'.*--firewall-interface eth0"
check not-covered "UFW stays off" not called "ufw --force enable"
answer_script not-covered-enter firewall.sh '||'
check not-covered-enter "Enter does not close it either" not called "ufw --force enable"
fake_sockets 192.0.2.9
run_script covered firewall.sh --defaults
check covered "a login from the range is fine" has_exit_code 0
check covered "no rule is added" equals "" "$(firewall_changes covered)"
check covered "UFW turns on" called "ufw --force enable"

#@ firewall
reset_system
fake_sockets 198.51.100.7
add_firewall_rule 'allow in on tailscale0'
fake tailscale ':'

test_case "firewall: UFW off with a rule for Tailscale only, the main network stays open"
run_script tailscale-only firewall.sh --defaults
check tailscale-only "exit code 0" has_exit_code 0
check tailscale-only "SSH opens on eth0" called_like "^ufw allow in on eth0 to any port 22 "

test_case "firewall: UFW off with a rule that closes SSH"
echo 'ufw deny 22/tcp' > "$test_folder/flag.firewall-rules"
run_script denied firewall.sh --defaults
check denied "exit code 1" has_exit_code 1
check denied "the error names the rule" shows "ERROR.*Your own UFW rule 'deny 22/tcp' closes SSH"
check denied "UFW stays off" not called "ufw --force enable"

#@ firewall
reset_system
fake_sockets 198.51.100.7

test_case "firewall: UFW off, your own rule that closes the login of now is named"
add_firewall_rule 'deny in on eth0 to any port 22'
run_script closed-interface firewall.sh --defaults
check closed-interface "exit code 1" has_exit_code 1
check closed-interface "the error names the rule" shows "ERROR.*'deny in on eth0 to any port 22' closes SSH"
check closed-interface "UFW stays off" not called "ufw --force enable"
run_script closed-but-given firewall.sh --firewall-interface eth0
check closed-but-given "the option does not lock you out" has_exit_code 1
check closed-but-given "the error names the rule too" shows "ERROR.*'deny in on eth0 to any port 22' closes SSH"
check closed-but-given "UFW stays off with the option" not called "ufw --force enable"
printf '%s\n' 'ufw deny from 198.51.100.0/24 to any port 22 proto tcp' 'ufw allow 22/tcp' > "$test_folder/flag.firewall-rules"
run_script closed-range firewall.sh --defaults
check closed-range "exit code 1" has_exit_code 1
check closed-range "the error names the range" shows "ERROR.*'deny from 198\.51\.100\.0/24 to any port 22 proto tcp' closes"
check closed-range "UFW stays off" not called "ufw --force enable"

test_case "firewall: UFW off, a rule that closes SSH for an IPv6 range"
# UFW prints this one last, also when it comes first.
printf '%s\n' 'ufw allow 22/tcp' 'ufw deny from 2001:db8::/32 to any port 22 proto tcp' > "$test_folder/flag.firewall-rules"
echo '0 0 [2001:db8::5]:22 [2001:db8::9]:50000' > "$test_folder/flag.logins"
fake ip '
    case "$*" in
        "route show default") echo "default via 192.0.2.1 dev eth0" ;;
        "-br addr show") echo "eth0 UP 10.0.0.5/24 2001:db8::5/64" ;;
        *tailscale0) exit 1 ;;
    esac'
run_script closed-ipv6 firewall.sh --defaults
check closed-ipv6 "exit code 1" has_exit_code 1
check closed-ipv6 "the error names the rule" shows "ERROR.*'deny from 2001:db8::/32 to any port 22 proto tcp' closes"
check closed-ipv6 "UFW stays off" not called "ufw --force enable"

#@ firewall
reset_system
test_case "firewall: UFW off, a rule that bans one address or opens lo does not count as SSH being open"
for only_rule in 'deny from 203.0.113.7' 'allow in on lo'; do
    echo "ufw $only_rule" > "$test_folder/flag.firewall-rules"
    run_script "only-$only_rule" firewall.sh --defaults
    check "only-$only_rule" "SSH opens on eth0 next to '$only_rule'" \
        equals "allow in on eth0 to any port 22 proto tcp" "$(firewall_changes "only-$only_rule")"
done

#@ firewall
reset_system
fake_sockets '' 'tcp LISTEN 0 128 0.0.0.0:2222 0.0.0.0:* users:(("sshd",pid=9,fd=3))'
echo '0 0 10.0.0.5:2222 198.51.100.7:50000 users:(("sshd-session",pid=10,fd=4))' > "$test_folder/flag.logins"

test_case "firewall: UFW off, a login on a port that sshd -T does not name"
run_script other-port firewall.sh --defaults
check other-port "exit code 1" has_exit_code 1
check other-port "the error names the option" shows "ERROR.*'198\.51\.100\.7' over 'eth0'.*--firewall-allow-ports 2222"
check other-port "UFW stays off" not called "ufw --force enable"
run_script other-port-given firewall.sh --defaults --firewall-allow-ports 2222
check other-port-given "with the option it turns on" called "ufw --force enable"

#@ firewall
reset_system
fake_sockets ''
echo '0 0 100.64.0.1:22 100.64.0.9:50000' > "$test_folder/flag.logins"
touch "$test_folder/flag.tailscale"
add_firewall_rule 'allow in on eth0 to any port 22 proto tcp'
fake iptables-save 'cat "$TEST_FOLDER/flag.iptables" 2>/dev/null'

test_case "firewall: UFW off, a login over Tailscale"
run_script tailscale-own-rules-off firewall.sh --defaults
check tailscale-own-rules-off "SSH opens there when Tailscale has no firewall rules" \
    equals "allow in on tailscale0 to any port 22 proto tcp" "$(firewall_changes tailscale-own-rules-off)"
echo '-A INPUT -j ts-input' > "$test_folder/flag.iptables"
run_script tailscale-own-rules-on firewall.sh --defaults
check tailscale-own-rules-on "nothing opens when Tailscale lets it in" equals "" "$(firewall_changes tailscale-own-rules-on)"

#@ firewall
reset_system
touch "$test_folder/flag.firewall-on" "$test_folder/flag.tailscale"

test_case "firewall: UFW on, your own rule that closes SSH on an interface stays"
add_firewall_rule 'deny in on eth0 to any port 22 proto tcp'
add_firewall_rule 'allow 22/tcp'
run_script own-deny firewall.sh --defaults
check own-deny "exit code 0" has_exit_code 0
check own-deny "no rule changes" equals "" "$(firewall_changes own-deny)"
run_script own-deny-given firewall.sh --firewall-interface eth0
check own-deny-given "nor with the option, as UFW would replace yours" equals "" "$(firewall_changes own-deny-given)"
check own-deny-given "a warning names it" shows "WARN.*'deny in on eth0 to any port 22 proto tcp'"

test_case "firewall: UFW on, and no rule lets SSH in"
echo 'ufw allow 443/tcp' > "$test_folder/flag.firewall-rules"
run_script no-ssh-rule firewall.sh --defaults
check no-ssh-rule "exit code 0" has_exit_code 0
check no-ssh-rule "nothing opens with --defaults" equals "" "$(firewall_changes no-ssh-rule)"
check no-ssh-rule "one warning says so" shows_times 1 "WARN.*no rule lets SSH in"
answer_script no-ssh-rule-enter firewall.sh '|'
check no-ssh-rule-enter "exit code 0" has_exit_code 0
check no-ssh-rule-enter "nor with Enter" equals "" "$(firewall_changes no-ssh-rule-enter)"

#@ firewall
reset_system
touch "$test_folder/flag.firewall-on"
fake sshd '[ "$1" != -T ] || cat "$TEST_FOLDER/flag.ssh-ports"'

test_case "firewall: UFW on, SSH on two ports of which one is open"
printf 'port %s\n' 22 2222 > "$test_folder/flag.ssh-ports"
add_firewall_rule 'allow in on eth0 to any port 2222 proto tcp'
run_script one-of-two firewall.sh --defaults
check one-of-two "exit code 0" has_exit_code 0
check one-of-two "the other port stays closed" equals "" "$(firewall_changes one-of-two)"

test_case "firewall: UFW on, SSH moved to a new port"
echo 'port 2222' > "$test_folder/flag.ssh-ports"
echo "ufw allow in on eth1 to any port 22 proto tcp comment 'fus: SSH over eth1 on port 22'" > "$test_folder/flag.firewall-rules"
fake_sockets ''
echo '0 0 10.0.1.5:22 198.51.100.7:50000 users:(("sshd",pid=10,fd=4))' > "$test_folder/flag.logins"
run_script moved-port firewall.sh --defaults
check moved-port "exit code 0, also with a login from before" has_exit_code 0
check moved-port "the new port opens on the same interface only" equals "allow in on eth1 to any port 2222 proto tcp
delete allow in on eth1 to any port 22 proto tcp" "$(firewall_changes moved-port)"

#@ firewall
reset_system
fake sshd '[ "$1" != -T ] || cat "$TEST_FOLDER/flag.ssh-ports"'
# This UFW keeps its rules. As in the real one, a new rule takes the place of the same rule with another note.
fake ufw '
    rules="$TEST_FOLDER/flag.firewall-rules"
    [ "$1" != delete ] || { deleted=1; shift; }
    words="$*"
    rule=${words%% comment *}
    case $1 in
        show) cat "$rules" ;;
        status) printf "Status: active\nDefault: deny (incoming), allow (outgoing), disabled (routed)\n" ;;
        allow)
            grep -v -e "^ufw $rule\$" -e "^ufw $rule comment " "$rules" > "$rules.new"
            [ -n "${deleted:-}" ] || printf "ufw %s comment \047%s\047\n" "$rule" "${words#* comment }" >> "$rules.new"
            mv "$rules.new" "$rules" ;;
    esac'

test_case "firewall: UFW on, an extra port that SSH uses now stays open"
printf 'port %s\n' 22 2222 > "$test_folder/flag.ssh-ports"
add_firewall_rule 'allow in on eth0 to any port 22 proto tcp' 'fus: SSH over eth0 on port 22'
add_firewall_rule 'allow in on eth0 to any port 2222 proto tcp' 'fus: Extra port 2222/tcp over eth0'
run_script extra-port-and-22 firewall.sh --defaults
check extra-port-and-22 "exit code 0" has_exit_code 0
check extra-port-and-22 "both ports are open, each with a note for SSH" \
    equals "ufw allow in on eth0 to any port 22 proto tcp comment 'fus: SSH over eth0 on port 22'
ufw allow in on eth0 to any port 2222 proto tcp comment 'fus: SSH over eth0 on port 2222'" \
    "$(cat "$test_folder/flag.firewall-rules")"

test_case "firewall: UFW on, SSH moved to an extra port, next to your own rule for the old port"
echo 'port 2222' > "$test_folder/flag.ssh-ports"
echo 'ufw allow in on eth0 to any port 22 proto tcp' > "$test_folder/flag.firewall-rules"
add_firewall_rule 'allow in on eth0 to any port 2222 proto tcp' 'fus: Extra port 2222/tcp over eth0'
run_script moved-to-extra-port firewall.sh --defaults
check moved-to-extra-port "exit code 0" has_exit_code 0
check moved-to-extra-port "the new port is open, and your own rule stays" \
    equals "ufw allow in on eth0 to any port 22 proto tcp
ufw allow in on eth0 to any port 2222 proto tcp comment 'fus: SSH over eth0 on port 2222'" \
    "$(cat "$test_folder/flag.firewall-rules")"

#@ firewall
use_system fedora dnf
rm "$test_folder"/bin/ufw*
mkdir -p "$test_folder/root/etc/ufw"
ufw_settings=$test_folder/root/etc/ufw/ufw.conf
firewall_rules=$test_folder/flag.firewall-rules
# The UFW of Fedora. It is marked as on while it is off, and then it writes a new rule but fails. It is only on with flag.firewall-on.
fedora_ufw='
    echo "ufw $*" >> "$TEST_FOLDER/calls"
    settings="$TEST_FOLDER/root/etc/ufw/ufw.conf"
    rules="$TEST_FOLDER/flag.firewall-rules"
    words="$*"
    case $words in
        "show added") cat "$rules" ;;
        status*) [ -f "$TEST_FOLDER/flag.firewall-on" ] && echo "Status: active" || echo "Status: inactive" ;;
        disable) echo ENABLED=no > "$settings" ;;
        "--force enable") echo ENABLED=yes > "$settings" ;;
        "delete "*) grep -vxF "ufw ${words#delete }" "$rules" > "$rules.new"; mv "$rules.new" "$rules" ;;
        allow*)
            printf "ufw %s comment \047%s\047\n" "${words%% comment *}" "${words#* comment }" >> "$rules"
            [ -f "$TEST_FOLDER/flag.firewall-on" ] || ! grep -q yes "$settings" || { echo "ERROR: problem running"; exit 1; } ;;
    esac'
package_rules='ufw allow SSH
ufw allow to 224.0.0.251 app mDNS'
eth0_rule="ufw allow in on eth0 to any port 22 proto tcp comment 'fus: SSH over eth0 on port 22'"
ssh_call='ufw allow in on eth0 to any port 22 proto tcp comment fus: SSH over eth0 on port 22'
# The install brings UFW, its settings and its rules.
printf '%s\n' "$fedora_ufw" > "$test_folder/package-ufw"
printf '%s\n' "$package_rules" > "$test_folder/package-rules"
fake dnf '
    echo "dnf $*" >> "$TEST_FOLDER/calls"
    [ "$*" = "install -y ufw" ] || exit 0
    cp "$TEST_FOLDER/package-ufw" "$TEST_FOLDER/bin/ufw.fake"
    ln "$STORE/fake" "$TEST_FOLDER/bin/ufw"
    cat "$TEST_FOLDER/package-rules" >> "$TEST_FOLDER/flag.firewall-rules"
    echo ENABLED=yes > "$TEST_FOLDER/root/etc/ufw/ufw.conf"'

test_case "firewall: the UFW package of Fedora is marked as on while it is off, and opens SSH everywhere"
run_script fedora-install firewall.sh --defaults
check fedora-install "exit code 0" has_exit_code 0
check fedora-install "it is marked as off before the first rule" called_before "ufw disable" "$ssh_call"
check fedora-install "the SSH rule of the package goes after ours is in" called_before "$ssh_call" "ufw delete allow SSH"
check fedora-install "one line says so" shows_times 1 "INFO.*Removing the rule 'allow SSH' of the UFW package"
check fedora-install "SSH is only open on eth0, and mDNS stays" equals "ufw allow to 224.0.0.251 app mDNS
$eth0_rule" "$(cat "$firewall_rules")"
check fedora-install "it is on at the end" file_has "$ufw_settings" "^ENABLED=yes$"

test_case "firewall: a second run after one that stopped at the first rule"
printf '%s\n' "$package_rules" "$eth0_rule" > "$firewall_rules"
run_script fedora-again firewall.sh --firewall-interface eth1
check fedora-again "exit code 0" has_exit_code 0
check fedora-again "it is marked as off first" called "ufw disable"
check fedora-again "the rule can be yours now, so it stays" file_has "$firewall_rules" "^ufw allow SSH$"

test_case "firewall: a UFW that is really on is never turned off"
touch "$test_folder/flag.firewall-on"
run_script fedora-active firewall.sh --firewall-interface eth0
check fedora-active "exit code 0" has_exit_code 0
check fedora-active "no disable" not called "ufw disable"

test_case "firewall: rules that were there before the install are yours"
rm "$test_folder"/bin/ufw* "$test_folder/flag.firewall-on"
touch "$test_folder/root/etc/ufw/user.rules"
run_script rules-from-before firewall.sh --defaults
check rules-from-before "exit code 0" has_exit_code 0
check rules-from-before "your SSH rule stays" file_has "$firewall_rules" "^ufw allow SSH$"

#@ firewall
reset_system
fake_sockets '' "$web_listener" 'udp UNCONN 0 0 0.0.0.0:51820 0.0.0.0:*' 'udp UNCONN 0 0 0.0.0.0:5000 0.0.0.0:*' \
    'tcp LISTEN 0 128 0.0.0.0:22 0.0.0.0:*' 'tcp LISTEN 0 9 127.0.0.1:3306 0.0.0.0:*' \
    'tcp LISTEN 0 9 0.0.0.0:9000 0.0.0.0:* users:(("docker-proxy",pid=8,fd=4))'
add_firewall_rule 'allow 51820/udp'
add_firewall_rule 'allow 5000/tcp'
closing_ports="WARN.*UFW will close: '5000/udp', '8080/tcp (nginx)'\."

test_case "firewall: UFW off, programs that lose their port are named"
answer_script turn-on-enter firewall.sh '||'
check turn-on-enter "the two ports that no rule opens" shows "$closing_ports"
check turn-on-enter "Enter leaves UFW off" not called "ufw --force enable"
check turn-on-enter "and changes no rule" equals "" "$(firewall_changes turn-on-enter)"
check turn-on-enter "this is not shown as a failure" not shows Failed
answer_script turn-on-yes firewall.sh '||y'
check turn-on-yes "a yes turns it on" called "ufw --force enable"
run_script turn-on-alone firewall.sh --defaults
check turn-on-alone "without a person it turns on" called "ufw --force enable"
check turn-on-alone "with the same warning" shows "$closing_ports"

#@ firewall
reset_system
test_case "firewall: defaults of UFW"
ufw_defaults allow deny
run_script strict-outgoing firewall.sh --defaults
check strict-outgoing "exit code 0" has_exit_code 0
check strict-outgoing "the stricter outgoing default stays" not called_like "^ufw default .* outgoing"
check strict-outgoing "the new incoming default is told" shows "WARN.*incoming traffic was 'allow'\. It is 'deny' now"

#@ firewall
reset_system
test_case "firewall: own rules outside of UFW"
printf '%s\n' '-A FORWARD -j DOCKER-USER' '-A POSTROUTING -s 172.18.0.2/32 -d 172.18.0.2/32 -p tcp -j MASQUERADE' \
    '-A INPUT -p tcp -m multiport --dports 22 -j f2b-sshd' '-A INPUT -j ts-input' > "$test_folder/flag.iptables"
fake iptables-save 'cat "$TEST_FOLDER/flag.iptables"'
fake nft 'cat "$TEST_FOLDER/flag.nftables" 2>/dev/null'
run_script other-programs firewall.sh --defaults
check other-programs "none of Docker, Fail2Ban and Tailscale counts" not shows "outside of UFW"
printf '%s\n' 'table inet filter {' '    chain input {' '        type filter hook input priority filter; policy accept;' \
    '        tcp dport 25 drop' '    }' '}' > "$test_folder/flag.nftables"
run_script own-rule firewall.sh --defaults
check own-rule "a warning with the rule" shows "WARN.*outside of UFW, such as 'tcp dport 25 drop'"
check own-rule "UFW turns on" called "ufw --force enable"

#@ firewall
reset_system
touch "$test_folder/flag.firewall-on" "$test_folder/flag.tailscale"
add_firewall_rule 'allow OpenSSH'
add_firewall_rule 'route allow in on tailscale0 out on eth0 to 192.0.2.0/24'

test_case "firewall: your own forward rule for Tailscale is not made wider"
fake tailscale 'echo "{ \"AdvertiseRoutes\": [ \"0.0.0.0/0\", \"::/0\" ], \"NetfilterMode\": 1 }"'
answer_script own-forward firewall.sh '||'
check own-forward "exit code 0" has_exit_code 0
check own-forward "it names only the exit node, and yes is the default" \
    shows "Add an allow rule to let Tailscale devices .* are off, so the exit node needs it (Y/n)"
check own-forward "no other forward rule" not called_like "^ufw route"

test_case "ask: firewall, no question about Tailscale when its own firewall rules are on"
fake tailscale 'echo "{ \"AdvertiseRoutes\": [ \"192.0.2.0/24\" ], \"NetfilterMode\": 2 }"'
add_firewall_rule 'route allow in on tailscale0 out on eth0' 'fus: Forward Tailscale to eth0'
answer_script own-rules-on firewall.sh '|'
check own-rules-on "exit code 0" has_exit_code 0
check own-rules-on "it does not ask" not shows "Add an allow rule"
check own-rules-on "a line says why" \
    shows "INFO.*Not asked about an allow rule for Tailscale devices: Tailscale's own firewall rules are on"
check own-rules-on "the forward rule of an earlier run stays" not called_like "^ufw route"

#@ tailscale
reset_system
# Usage: tailscale_with PREFS. A device that is signed in, with these settings.
tailscale_with() {
    printf '%s\n' "$1" > "$test_folder/flag.prefs"
    fake tailscale 'echo "tailscale $*" >> "$TEST_FOLDER/calls"; [ "$1" != debug ] || cat "$TEST_FOLDER/flag.prefs"'
}

test_case "tailscale: what is turned off on a signed-in device stays off"
tailscale_with '{ "CorpDNS": false, "AutoUpdate": { "Check": true, "Apply": false }, "AdvertiseRoutes": [ "192.0.2.0/24" ] }'
run_script turned-off tailscale.sh --defaults
check turned-off "exit code 0" has_exit_code 0
check turned-off "no setting changes" not called_like "^tailscale set"

test_case "tailscale: updates that nobody chose turn on"
tailscale_with '{ "CorpDNS": true, "AutoUpdate": { "Check": true, "Apply": null } }'
run_script not-chosen tailscale.sh --defaults
check not-chosen "updates are on" called "tailscale set --auto-update=true"

#@ remote-desktop
reset_system
fake xfce4-session ':'
fake startplasma-x11 ':'
touch "$test_folder/flag.firewall-on"
add_firewall_rule 'allow in on eth1 from 192.0.2.0/24 to any port 3389 proto tcp'
printf '%s\n' '# not xfce4-session' 'exec startplasma-x11' > "$test_folder/root/home/me/.xsession"

test_case "rdp: --defaults uses your own rule and the desktop of now"
run_script own-rule remote-desktop.sh --user me --defaults
check own-rule "exit code 0" has_exit_code 0
check own-rule "KDE stays" file_has "$test_folder/root/home/me/.xsession" "^exec startplasma-x11$"
check own-rule "the port opens for nobody else" equals "" "$(firewall_changes own-rule)"
echo 'ufw allow in on eth1 to any port 3389' > "$test_folder/flag.firewall-rules"
run_script own-open-rule remote-desktop.sh --user me --defaults
check own-open-rule "a rule for all addresses gives the interface too" \
    equals "allow in on eth1 to any port 3389 proto tcp" "$(firewall_changes own-open-rule)"
