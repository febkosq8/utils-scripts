#!/bin/bash
# Test cases: SSH, firewall and remote access. Run them with tests/run.sh --step network, or only those of one script with
# tests/run.sh NAME.
#
# See the section Tests in AGENTS.md for how to write a case, and tests/lib/checks.sh for an example. A block starts with a "#@ name"
# line that names the scripts it covers. It has a shell and a fake system of its own, so it uses nothing from another block.
# What is above the first block is loaded before each of them.

ssh_settings="$test_folder/root/etc/ssh/sshd_config.d/00-harden-ssh.conf"
main_ssh_settings="$test_folder/root/etc/ssh/sshd_config"
default_ssh_settings="$test_folder/root/usr/share/openssh/sshd_config"
fail2ban_settings="$test_folder/root/etc/fail2ban/jail.d/zz-sshd.local"

# As on Debian and Ubuntu: the system keeps a copy of its default SSH settings file.
keep_default_ssh_settings() {
    mkdir -p "${default_ssh_settings%/*}"
    cp "$main_ssh_settings" "$default_ssh_settings"
}

# Usage: check_row_notes RUN "TEXT" ROWS. ROWS has the line number and the note of every row that the table gets, with a space between
# them. In the output of a full run a long path can wrap any cell, so look there only for the number and the first word of a setting.
check_row_notes() {
    run_function "$1" harden-ssh.sh 'find_default_config; config_rows | cut -f 1,3 | tr "\t" " "'
    check "$1" "$2" equals "$3" "$(cat "$runs/$1/output")"
}

# Usage: write_old_ssh_settings LINE... A file that someone changed by hand: LINE comes first, and the Include last.
write_old_ssh_settings() {
    printf '%s\n' "$@" 'Banner /etc/issue.net' "HostKey $test_folder/hostkey" 'UsePAM yes' \
        "Include $test_folder/root/etc/ssh/sshd_config.d/*.conf" > "$main_ssh_settings"
    chmod 600 "$main_ssh_settings"
    cp "$main_ssh_settings" "$test_folder/old-main-settings"
}

# Usage: has_settings FILE LINE... Every LINE is in FILE, exactly like that.
has_settings() {
    local settings_file=$1 line missing=
    shift
    for line in "$@"; do
        grep -qxF -e "$line" "$settings_file" || missing="$missing$line"$'\n'
    done
    [ -z "$missing" ] || { printf 'Not in the file:\n%s' "$missing"; return 1; }
}

# Usage: without_time FILE. Prints log lines without the time in front.
without_time() {
    sed -E "s/^\[$time_pattern\] //" "$1"
}

# Usage: check_ssh_not_changed RUN. For a run of harden-ssh.sh that was refused, on a system that had no settings file of it.
check_ssh_not_changed() {
    check "$1" "exit code 1" has_exit_code 1
    check "$1" "there is no new SSH settings file" not test -e "$ssh_settings"
    check "$1" "SSH does not restart" not called_like restart
}

# Usage: add_firewall_rule RULE [NOTE]. Adds a rule to the ones that the fake UFW has, in the form of "ufw show added".
# Rules that the scripts made have a note that starts with "fus: ".
add_firewall_rule() {
    printf '%s\n' "ufw $1${2:+ comment '$2'}" >> "$test_folder/flag.firewall-rules"
}

# Usage: firewall_changes RUN. Prints every rule that a run adds or deletes, in order and without its note.
firewall_changes() {
    sed -n -E -e 's/ comment .*//' -e 's/^ufw ((route )?(allow|limit|delete) .*)/\1/p' "$runs/$1/calls"
}

# Usage: link_authorized_keys. As for root on Proxmox: authorized_keys of the user me is a link to $linked_file, which has one key.
link_authorized_keys() {
    ssh_folder="$test_folder/root/home/me/.ssh"
    authorized_keys="$ssh_folder/authorized_keys"
    linked_file="$test_folder/root/priv/authorized_keys"
    mkdir "$test_folder/root/priv"
    echo 'ssh-ed25519 AAAAone one' > "$test_folder/keys"
    echo 'ssh-rsa AAAAown own' > "$linked_file"
    rm "$authorized_keys"
    ln -s ../../../priv/authorized_keys "$authorized_keys"
}

#@ harden-ssh
reset_system

test_case "harden works"
SUDO_USER=ubuntu run_script one-user harden-ssh.sh --ssh-port 2222 --user me
check one-user "exit code 0" has_exit_code 0
check one-user "a warning that ubuntu, who called sudo, loses the login" \
    shows "WARN.*You run this as 'ubuntu', who will not be able to log in over SSH"
check one-user "port 2222 and all 9 login limits are in the SSH settings file" has_settings "$ssh_settings" 'Port 2222' \
    'PermitRootLogin no' 'PermitEmptyPasswords no' 'PubkeyAuthentication yes' 'PasswordAuthentication no' \
    'KbdInteractiveAuthentication no' 'DisableForwarding no' 'X11Forwarding no' 'MaxAuthTries 3' 'AllowUsers me'
check one-user "the file has our header" has_header "$ssh_settings" "SSH server settings"
check one-user "a comment above the users says how to add one" \
    equals "# Only these users can log in. For more than one, put a space between the names: AllowUsers <userName> <userName>" \
    "$(grep -B 1 "^AllowUsers" "$ssh_settings" | head -1)"
check one-user "the real sshd finds no error in the settings" "$STORE/bin/sshd" -t
check one-user "the SSH service restarts" called_like "restart ssh.service"
check one-user "a warning to keep the session open" shows "\[WARN\].*Keep this session open"

test_case "harden again, two users"
SUDO_USER=ubuntu run_script two-users harden-ssh.sh --ssh-port 2222 --user me --user ubuntu
check two-users "exit code 0" has_exit_code 0
check two-users "only me and ubuntu may log in" file_has "$ssh_settings" "^AllowUsers me ubuntu$"
check two-users "no warning about ubuntu" not shows "will not be able to log in"

test_case "dead port brings old settings back"
cp "$ssh_settings" "$test_folder/old-settings"
touch "$test_folder/flag.ssh-port-closed"
run_script closed-port harden-ssh.sh --ssh-port 3333 --user me
check closed-port "exit code 1" has_exit_code 1
check closed-port "the settings file is as it was before" cmp "$ssh_settings" "$test_folder/old-settings"
check closed-port "the output says the old settings are back" shows "old settings are back"

rm "$test_folder/flag.ssh-port-closed"
# Another program has the port on IPv4. With flag.late it takes it only after the new settings are written, so the first look misses it.
fake ss '
    [ ! -f "$TEST_FOLDER/flag.late" ] || grep -q 3333 "$TEST_FOLDER/root/etc/ssh/sshd_config.d/00-harden-ssh.conf" || exit 0
    echo "LISTEN 0 128 0.0.0.0:3333 0.0.0.0:* users:((\"nginx\",pid=5,fd=3))"
    [ ! -f "$TEST_FOLDER/flag.late" ] || echo "LISTEN 0 128 [::]:3333 [::]:* users:((\"sshd\",pid=77,fd=3))"'
test_case "a port that another program has on IPv4 only"
run_script taken-port harden-ssh.sh --ssh-port 3333 --user me
check taken-port "exit code 1" has_exit_code 1
check taken-port "the error names the program and its address" \
    shows "ERROR.*port '3333' already: 'nginx', on '0\.0\.0\.0'\. Nothing was changed"
check taken-port "SSH does not restart" not called_like restart
touch "$test_folder/flag.late"
run_script taken-late harden-ssh.sh --ssh-port 3333 --user me
check taken-late "taken right before the restart: exit code 1" has_exit_code 1
check taken-late "taken right before the restart: the old settings are back" shows "ERROR.*on '0\.0\.0\.0'\. The old settings are back"
check none "the settings file is as it was before" cmp "$ssh_settings" "$test_folder/old-settings"
rm "$test_folder/bin/ss" "$test_folder/bin/ss.fake" "$test_folder/flag.late"
touch "$test_folder/flag.ssh-port-closed"

# The fake sleep is only called while the script waits for the port.
for signal in HUP TERM QUIT; do
    test_case "stopped with $signal while SSH is away: old settings come back"
    fake sleep "kill -$signal \"\$PPID\""
    run_script "stopped-$signal" harden-ssh.sh --ssh-port 3333 --user me
    check "stopped-$signal" "the settings file is as it was before" cmp "$ssh_settings" "$test_folder/old-settings"
    check "stopped-$signal" "SSH restarts with the new settings, and again with the old ones" \
        equals 2 "$(grep -c "restart ssh.service" "$runs/stopped-$signal/calls")"
    check "stopped-$signal" "the output says the old settings are back" shows "WARN.*old settings are back"
done

test_case "stopped before the new settings are checked: old settings come back"
fake sshd '[ "$1" != -t ] || kill -TERM "$PPID"; exec "$STORE/bin/sshd" "$@"'
run_script stopped-early harden-ssh.sh --ssh-port 3333 --user me
check stopped-early "exit code 143" has_exit_code 143
check stopped-early "the settings file is as it was before" cmp "$ssh_settings" "$test_folder/old-settings"
check stopped-early "SSH does not restart" not called_like restart

#@ harden-ssh
# One run on a system that has both, as a step of setup-machine.sh with the firewall after it.
reset_system
touch "$test_folder/flag.ssh-socket"
fake getenforce 'echo Enforcing'
fake semanage 'echo "semanage $*" >> "$TEST_FOLDER/calls"; [ "$2" != -l ] || echo "ssh_port_t   tcp   22"'
FEBKOSQ8_SETUP_STEPS='harden-ssh firewall' run_script socket-and-selinux harden-ssh.sh --ssh-port 2222 --user me

test_case "socket systems"
check socket-and-selinux "exit code 0" has_exit_code 0
check socket-and-selinux "only the script that is no later step must run again" shows "WARN.*SSH port changed\. Run again: fail2ban\.sh\.$"
check socket-and-selinux "the SSH service stops" called_like "stop ssh.service"
check socket-and-selinux "the SSH socket restarts" called_like "restart ssh.socket"

test_case "SELinux port added"
check socket-and-selinux "SELinux allows SSH on TCP port 2222" called "semanage port -a -t ssh_port_t -p tcp 2222"

test_case "SELinux port taken out again with the old settings"
fake semanage '
    echo "semanage $*" >> "$TEST_FOLDER/calls"
    case $2 in
        -l) echo "ssh_port_t   tcp   $(cat "$TEST_FOLDER/selinux-ports")" ;;
        -a) echo "$7, 2222, 22" > "$TEST_FOLDER/selinux-ports" ;;
    esac'
echo '2222, 22' > "$test_folder/selinux-ports"
touch "$test_folder/flag.ssh-port-closed"
run_script selinux-undo harden-ssh.sh --ssh-port 3333 --user me
check selinux-undo "exit code 1" has_exit_code 1
check selinux-undo "the port of this run goes" called "semanage port -d -t ssh_port_t -p tcp 3333"
echo '3333, 2222, 22' > "$test_folder/selinux-ports"
run_script selinux-own-port harden-ssh.sh --ssh-port 3333 --user me
check selinux-own-port "a port that was there before stays" not called_like "semanage port -d"

#@ harden-ssh
# As on Debian: the socket listens on port 22, whatever the SSH settings say. At first it is on, and the service is not.
reset_system
socket_flag="$test_folder/flag.ssh-socket"
service_flag="$test_folder/flag.ssh-service"
fake systemctl '
    echo "systemctl $*" >> "$TEST_FOLDER/calls"
    case "$*" in
        "show -p Listen ssh.socket") echo "Listen=[::]:22 (Stream)" ;;
        "show -p MainPID ssh.service") echo MainPID=77 ;;
        "is-enabled --quiet ssh.socket"|"is-active --quiet ssh.socket") [ -f "$TEST_FOLDER/flag.ssh-socket" ] ;;
        "is-enabled --quiet ssh.service") [ -f "$TEST_FOLDER/flag.ssh-service" ] ;;
        "enable --quiet ssh.socket") touch "$TEST_FOLDER/flag.ssh-socket" ;;
        "disable --quiet --now ssh.socket") rm "$TEST_FOLDER/flag.ssh-socket" ;;
        "enable --quiet ssh.service") touch "$TEST_FOLDER/flag.ssh-service" ;;
        "disable --quiet ssh.service") rm "$TEST_FOLDER/flag.ssh-service" ;;
    esac'
# Nothing opens the new port while the socket is on.
fake ss '[ -f "$TEST_FOLDER/flag.ssh-socket" ] || . "$STORE/bin/ss.fake"'
touch "$socket_flag"

# Usage: check_socket_back RUN.
check_socket_back() {
    check "$1" "the socket is on at boot again" test -f "$socket_flag"
    check "$1" "the service is not on at boot, as before" not test -f "$service_flag"
    check "$1" "the socket starts last, after the service stops" \
        equals $'systemctl stop ssh.service\nsystemctl restart ssh.socket' "$(grep -E ' (stop|start|restart) ' "$runs/$1/calls" | tail -2)"
    check "$1" "the new settings file is gone" not test -f "$ssh_settings"
    check "$1" "the output says the old settings are back" shows "old settings are back\.$"
}

test_case "a socket that does not follow comes back when SSH does not start"
touch "$test_folder/flag.ssh-port-closed"
run_script fixed-socket-closed harden-ssh.sh --ssh-port 2222 --user me
check fixed-socket-closed "exit code 1" has_exit_code 1
check fixed-socket-closed "the socket was off" called "systemctl disable --quiet --now ssh.socket"
check_socket_back fixed-socket-closed

test_case "a socket that does not follow comes back when the script is stopped"
fake sleep 'kill -TERM "$PPID"'
run_script fixed-socket-stopped harden-ssh.sh --ssh-port 2222 --user me
check fixed-socket-stopped "exit code 143" has_exit_code 143
check_socket_back fixed-socket-stopped
rm "$test_folder/flag.ssh-port-closed"

test_case "a socket that does not follow goes off, and SSH opens the port"
run_script fixed-socket harden-ssh.sh --ssh-port 2222 --user me
check fixed-socket "exit code 0" has_exit_code 0
check fixed-socket "a line says why" shows "INFO.*'ssh\.socket' does not follow the SSH settings to port '2222'"
check fixed-socket "the socket is off" not test -f "$socket_flag"
check fixed-socket "the service is on at boot" test -f "$service_flag"
check fixed-socket "the service starts after the socket is off" \
    called_before "systemctl disable --quiet --now ssh.socket" "systemctl restart ssh.service"
run_script fixed-socket-again harden-ssh.sh --ssh-port 2222 --user me
check fixed-socket-again "a later run works too" has_exit_code 0
check fixed-socket-again "a later run leaves the socket alone" not called_like "able .*ssh\.socket$\|restart ssh\.socket"

test_case "the port of a socket is read right"
fake systemctl 'printf "%s\n" "$listen_lines"'
run_function socket-ports harden-ssh.sh '
    service=ssh
    # Usage: try_socket PORT LISTEN_LINES.
    try_socket() {
        listen_lines=$2
        if socket_uses_port "$1"; then echo "$1 yes"; else echo "$1 no"; fi
    }
    try_socket 2222 "Listen=[::]:2222 (Stream)"
    try_socket 2223 "Listen=0.0.0.0:2223 (Stream)
Listen=[::]:2223 (Stream)"
    try_socket 2224 "Listen=192.0.2.1:22 (Stream)
Listen=192.0.2.1:2224 (Stream)"
    try_socket 2225 "Listen=[fe80::1]:2225%eth0 (Stream)"
    try_socket 2226 "Listen="
    try_socket 22 "Listen=[::]:2222 (Stream)"
    try_socket 222 "Listen=0.0.0.0:2222 (Stream)"
    try_socket 3333 "Listen=[2001:db8::3333]:22 (Stream)"
    try_socket 3334 "Listen=/run/ssh:3334 (Stream)"'
check socket-ports "yes for the same port on any address, and when systemd does not say" \
    equals $'2222 yes\n2223 yes\n2224 yes\n2225 yes\n2226 yes' "$(grep ' yes$' "$runs/socket-ports/output")"
check socket-ports "no for a longer port, a part of an address and a path" \
    equals $'22 no\n222 no\n3333 no\n3334 no' "$(grep ' no$' "$runs/socket-ports/output")"

#@ harden-ssh
reset_system
test_case "invalid config undone"
echo 'BadOption yes' > "$test_folder/root/etc/ssh/sshd_config.d/60-other.conf"
run_script bad-other-file harden-ssh.sh --ssh-port 2222 --user me
check_ssh_not_changed bad-other-file

reset_system
test_case "other Port line refused"
echo 'Port 22' >> "$main_ssh_settings"
run_script other-port harden-ssh.sh --ssh-port 2222 --user me
check_ssh_not_changed other-port
check other-port "an error that port 22 is set already" shows "already sets port '22'\."

reset_system
test_case "firewall: a closed port is refused, and one with a limit is fine"
touch "$test_folder/flag.firewall-on"
add_firewall_rule "limit 22/tcp"
run_script closed-in-firewall harden-ssh.sh --ssh-port 2222 --user me
check_ssh_not_changed closed-in-firewall
check closed-in-firewall "an error that the firewall does not allow the port" shows "The firewall does not allow port '2222'\."
run_script limit-in-firewall harden-ssh.sh --ssh-port 22 --user me
check limit-in-firewall "exit code 0" has_exit_code 0

#@ harden-ssh
# These lines come before the settings of the script, so they would win.
# Usage: add_earlier_line LINE.
add_earlier_line() {
    printf '%s\n' "$1" "$(cat "$main_ssh_settings")" > "$test_folder/new-settings"
    cp "$test_folder/new-settings" "$main_ssh_settings"
}
for earlier_line in 'PermitRootLogin yes' 'PasswordAuthentication yes' 'KbdInteractiveAuthentication yes' 'AllowUsers ubuntu'; do
    reset_system
    test_case "harden refuses an earlier line: $earlier_line"
    add_earlier_line "$earlier_line"
    run_script earlier-line harden-ssh.sh --ssh-port 2222 --user me
    check_ssh_not_changed earlier-line
    check earlier-line "an error about the other setting, with its place" \
        shows "ERROR.*Another SSH setting.*line '1' of '$main_ssh_settings'"
done

# The runs above show that a refusal stops the script, so these lines only need the function that looks at them.
test_case "harden refuses every line that keeps the user out"
reset_system
fake id 'case "$*" in -Gn*) echo users grp ;; "-u me") echo 1000 ;; esac'
printf '%s\n' 'AllowUsers me' 'KbdInteractiveAuthentication no' > "$ssh_settings"
cp "$main_ssh_settings" "$test_folder/main-settings"
# Usage: check_login_with RUN LINE [ALLOW_PASSWORD]. Lets sshd read LINE, and then looks if me can log in. ALLOW_PASSWORD is 0 or 1.
check_login_with() {
    cp "$test_folder/main-settings" "$main_ssh_settings"
    add_earlier_line "$2"
    run_function "$1" harden-ssh.sh "allow_password=${3:-0}"'
        port=22 users=" me" password_login=yes work_dir=$(mktemp -d)
        cp "$config_file" "$work_dir/previous.conf"
        trap "rm -rf \"$work_dir\"" 0
        check_login me
        echo "me can log in"'
}
line_count=0
for line in 'PubkeyAuthentication no' 'AllowGroups staff admin*' 'DenyUsers m*@*' 'DenyGroups gr?' \
    'AuthorizedKeysFile /keys/%u' $'Match User me\nPubkeyAuthentication no\nMatch all' \
    $'Match User me\nAuthenticationMethods publickey,keyboard-interactive\nMatch all' \
    $'Match User me\nKbdInteractiveAuthentication yes\nMatch all' $'Match User other\nAllowUsers other\nMatch all'; do
    line_count=$((line_count + 1))
    check_login_with "line-$line_count" "$line"
    check "line-$line_count" "an error with the place of ${line//$'\n'/;}" \
        shows "ERROR.*Another SSH setting.*line '[12]' of '$main_ssh_settings'"
done
key_folder=$test_folder/root/keys
mkdir "$key_folder"
mv "$test_folder/root/home/me/.ssh/authorized_keys" "$key_folder/1000"
harmless_lines="AllowUsers me
AllowGroups staff gr*
DenyUsers mel *@198.51.100.7
DenyGroups group
AuthenticationMethods publickey,password publickey
AuthorizedKeysFile $key_folder/%U"
check_login_with harmless-lines "$harmless_lines"
check harmless-lines "lines that keep nobody out are fine" shows "^me can log in$"
check harmless-lines "a warning about the address that DenyUsers blocks" shows "WARN.*DenyUsers.*from some addresses.*'\*@198\.51\.100\.7'"
rm "$key_folder/1000"
check_login_with only-password 'AuthenticationMethods publickey' 1
check only-password "a password does not help when SSH only takes keys" shows "ERROR.*AuthenticationMethods.*line '1' of"

#@ harden-ssh
reset_system
root_ssh_folder="$test_folder/root/home/root/.ssh"
mkdir -p "$root_ssh_folder"
key_with_command="no-pty,command=\"echo Please log in as ubuntu\" $public_key"
echo "$key_with_command" > "$test_folder/root/home/me/.ssh/authorized_keys"
echo "$key_with_command" > "$root_ssh_folder/authorized_keys"
fake passwd 'echo "$2 L x"'

test_case "nobody is locked out: a user with a key that only shows a message is refused"
run_script no-key harden-ssh.sh --ssh-port 2222 --user me
check_ssh_not_changed no-key
check no-key "an error that me has no key" shows "ERROR.*User 'me' has no SSH key in"
check no-key "no system command is called" not called_like .

test_case "nobody is locked out: root with a key that only shows a message is refused"
run_script root-without-login harden-ssh.sh --ssh-port 2222 --user ubuntu --ssh-allow-root-login
check_ssh_not_changed root-without-login
check root-without-login "an error that root has no key" shows "ERROR.*User 'root' has no SSH key in"

# The two runs above show that a refused user stops the script, so the other ones only need the function that looks at them.
test_case "nobody is locked out: who can log in"
run_function locked-passwords harden-ssh.sh '
    allow_root= allow_password=
    echo "root, not allowed: $(check_users root)"
    allow_root= allow_password=1
    echo "me, passwords allowed: $(check_users me)"
    allow_root=1 allow_password=1
    echo "root, passwords allowed: $(check_users root)"'
check locked-passwords "root is refused without the option for it" shows "^root, not allowed: Root login is turned off"
check locked-passwords "me is refused without a password and a key" \
    shows "^me, passwords allowed: User 'me' has no password, and no SSH key"
check locked-passwords "root is too" shows "^root, passwords allowed: User 'root' has no password, and no SSH key"
fake passwd 'echo "$2 P x"'
run_function with-password harden-ssh.sh '
    allow_root= allow_password=1
    echo "me: <$(check_users me)>"
    allow_password=
    echo "me, no passwords: <$(check_users me)>"'
check with-password "me is fine with a password when those are allowed" shows "^me: <>$"
check with-password "a password does not count when those are not allowed" shows "^me, no passwords: <User 'me' has no SSH key"

test_case "nobody is locked out: a name that SSH reads in another way is refused"
run_function odd-names harden-ssh.sh '
    allow_root= allow_password=1
    for name in "m*" "m?" "!me" "me@host" "#me" "-me" 1000; do check_users "$name"; done'
check odd-names "all 7 are refused" shows_times 7 "^Not a valid user name: "

test_case "keys in authorized_keys2 count, if SSH reads that file"
echo "$public_key" > "$test_folder/root/home/me/.ssh/authorized_keys2"
run_script second-file harden-ssh.sh --ssh-port 2222 --user me
check second-file "exit code 0" has_exit_code 0
rm "$ssh_settings"
echo 'AuthorizedKeysFile .ssh/authorized_keys' >> "$main_ssh_settings"
run_script second-file-not-read harden-ssh.sh --ssh-port 2222 --user me
check_ssh_not_changed second-file-not-read

test_case "login_key_lines: only lines with a key that opens a normal login"
good_lines='from="192.0.2.1, 192.0.2.2" ssh-ed25519 AAAAone
ssh-rsa AAAAtwo my command="x"
environment="A=x,command=y" sk-ssh-ed25519@openssh.com AAAAthree'
printf '%s\n' '' '# ssh-rsa AAAAcomment' '#ssh-rsa AAAAcomment' 'COMMAND="echo \"a\" b" ssh-rsa AAAAno' \
    'no-pty,expiry-time="20200101" ssh-rsa AAAAends' 'ssh-dss AAAAold' "$good_lines" \
    > "$test_folder/root/home/ubuntu/.ssh/authorized_keys"
run_function key-lines shared/questions.sh 'login_key_lines ubuntu; echo "exit code $?"; login_key_lines nobody; echo "exit code $?"'
check key-lines "three lines, as they are, and exit code 0 also without a file" \
    equals "$good_lines"$'\nexit code 0\nexit code 0' "$(cat "$runs/key-lines/output")"

#@ harden-ssh
reset_system
root_ssh_folder="$test_folder/root/home/root/.ssh"
mkdir -p "$root_ssh_folder"
echo "$public_key" > "$root_ssh_folder/authorized_keys"
password_warning="WARN.*try passwords"

test_case "login and forwarding flags: each sets its own value"
run_script root-login harden-ssh.sh --ssh-port 2222 --user me --ssh-allow-root-login --ssh-max-login-tries 10 --ssh-block-forwarding
check root-login "exit code 0" has_exit_code 0
check root-login "root needs a key, and nobody can use a password" has_settings "$ssh_settings" 'PermitRootLogin prohibit-password' \
    'PasswordAuthentication no' 'KbdInteractiveAuthentication no' 'AllowUsers root me'
check root-login "10 tries, and all forwarding is blocked" has_settings "$ssh_settings" 'MaxAuthTries 10' \
    'DisableForwarding yes' 'X11Forwarding no'
check root-login "no warning about passwords" shows_times 0 "$password_warning"
run_script password-login harden-ssh.sh --ssh-port 2222 --user me --ssh-allow-password-login --ssh-allow-x11-forwarding
check password-login "exit code 0" has_exit_code 0
check password-login "passwords are on, and root stays out" has_settings "$ssh_settings" 'PermitRootLogin no' \
    'PasswordAuthentication yes' 'KbdInteractiveAuthentication no' 'AllowUsers me'
check password-login "only X11 forwarding is on, and the tries stay at 10" has_settings "$ssh_settings" 'MaxAuthTries 10' \
    'DisableForwarding no' 'X11Forwarding yes'
check password-login "one warning about passwords" shows_times 1 "$password_warning"

test_case "login and forwarding flags: both logins, and off again"
run_script both-logins harden-ssh.sh --ssh-port 2222 --user me --ssh-allow-root-login --ssh-allow-password-login
check both-logins "exit code 0" has_exit_code 0
check both-logins "root can use a password too" has_settings "$ssh_settings" 'PermitRootLogin yes' \
    'PasswordAuthentication yes' 'KbdInteractiveAuthentication no' 'AllowUsers root me'
check both-logins "one warning about passwords" shows_times 1 "$password_warning"
run_script no-flags harden-ssh.sh --ssh-port 2222 --user me
check no-flags "exit code 0" has_exit_code 0
check no-flags "both logins are off" has_settings "$ssh_settings" 'PermitRootLogin no' 'PasswordAuthentication no' \
    'KbdInteractiveAuthentication no' 'AllowUsers me'
check no-flags "the tries and forwarding stay as they are" has_settings "$ssh_settings" 'MaxAuthTries 10' \
    'DisableForwarding no' 'X11Forwarding yes'
check no-flags "no warning about passwords" shows_times 0 "$password_warning"

test_case "login and forwarding flags: bad values are refused"
cp "$ssh_settings" "$test_folder/old-settings"
run_script both-forwarding harden-ssh.sh --ssh-port 2222 --user me --ssh-block-forwarding --ssh-allow-x11-forwarding
check both-forwarding "exit code 1" has_exit_code 1
check both-forwarding "an error that the two cannot go together" shows "ERROR.*cannot be used with --ssh-allow-x11-forwarding"
check both-forwarding "the settings are as before" cmp "$ssh_settings" "$test_folder/old-settings"
run_script too-many-tries harden-ssh.sh --ssh-port 2222 --user me --ssh-max-login-tries 11
check too-many-tries "exit code 1" has_exit_code 1
check too-many-tries "an error that names the 11 tries" shows "ERROR.*Not a number of login tries: '11'\."
check too-many-tries "the settings are as before" cmp "$ssh_settings" "$test_folder/old-settings"
run_script users-with-space harden-ssh.sh --ssh-port 2222 --user "me ubuntu"
check users-with-space "two names with a space: an error that says to repeat --user" \
    shows "ERROR.*not 'me ubuntu'.*repeat it: --user <userName> --user <userName>"
run_script users-with-comma harden-ssh.sh --ssh-port 2222 --user me,ubuntu
check users-with-comma "two names with a comma: an error that says to repeat --user" \
    shows "ERROR.*not 'me,ubuntu'.*repeat it: --user <userName> --user <userName>"
run_function no-tries harden-ssh.sh 'check_tries 0'
check no-tries "0 tries are refused too" shows "^Not a number of login tries: '0'\."

#@ harden-ssh
reset_system
keep_default_ssh_settings

test_case "ask: harden, bad port and tries asked again"
answer_script typed harden-ssh.sh $'99999|2222|| \e[B |15|6||y'
check typed "exit code 0" has_exit_code 0
check typed "the default SSH settings file gets no table" not shows "^ *Line  *Setting"
check typed "the state file says that no line can clash" state_file_has "DEBUG.*has no line of its own that can clash"
check typed "an error for port 99999" shows "ERROR.*Not a valid port: '99999'\."
check typed "an error for 15 tries" shows "ERROR.*Not a number of login tries: '15'\."
check typed "the answers are in the SSH settings file" has_settings "$ssh_settings" 'Port 2222' 'AllowUsers me ubuntu' \
    'MaxAuthTries 6' 'DisableForwarding no' 'X11Forwarding yes'

# Now me is the only user with a key.
test_case "ask: harden, only Enter on a rerun"
: > "$test_folder/root/home/ubuntu/.ssh/authorized_keys"
typed_settings=$(sed 's/^AllowUsers .*/AllowUsers me/' "$ssh_settings")
answer_script only-enter harden-ssh.sh '||||'
check only-enter "exit code 0" has_exit_code 0
check only-enter "the settings of the earlier run stay, with me as the only user" equals "$typed_settings" "$(cat "$ssh_settings")"
check only-enter "the port of now is the default" shows "SSH port to use. Enter keeps the one it uses now \[2222\]: "
check only-enter "root has no key, so root login stays off" shows "Root login stays off"
check only-enter "root login is not asked" not shows "Let root log in"
check only-enter "the only user with a key is not asked" shows "User 'me' may log in, as the only one"

# The user who called sudo has no key, another file sets the port, and an option has the answer about forwarding. Without a default
# file, a reset is not asked.
rm "$ssh_settings" "$default_ssh_settings"
echo 'Port 2200' >> "$main_ssh_settings"
SUDO_USER=ubuntu answer_script known-answers harden-ssh.sh '| |' --ssh-allow-x11-forwarding

test_case "ask: harden, answers that are known are not asked"
check known-answers "exit code 0" has_exit_code 0
check known-answers "the port of the other file is used" shows "SSH stays on port '2200'"
check known-answers "the port is not asked" not shows "SSH port to use"
check known-answers "the option also answers the question about blocking" \
    shows "INFO.* Block forwarding: 'no', from --ssh-allow-x11-forwarding\. Not asked\."
check known-answers "X11 forwarding is not asked" shows "INFO.* X11 forwarding: 'yes', from --ssh-allow-x11-forwarding\. Not asked\."

test_case "ask: harden, the user who runs it would be locked out"
check known-answers "a warning that names ubuntu" shows "WARN.*You run this as 'ubuntu', who will not be able to log in over SSH"
check known-answers "me is asked about, and not ticked" shows "\[ \] me "
check known-answers "me is not picked without a question" not shows "as the only one"
check known-answers "the ticked user may log in" file_has "$ssh_settings" "^AllowUsers me$"

test_case "ask: harden, a name with a dot and capitals is fine, one with a star is not offered"
mkdir -p "$test_folder"/root/home/{First.Last,a\*b}/.ssh
echo "$public_key" | tee "$test_folder/root/home/First.Last/.ssh/authorized_keys" > "$test_folder/root/home/a*b/.ssh/authorized_keys"
fake getent '
    [ $# = 1 ] || { echo "$2:x:1:1::$TEST_FOLDER/root/home/$2:/bin/sh"; exit; }
    for user in root "a*b" First.Last; do echo "$user:x:1000:1000::$TEST_FOLDER/root/home/$user:/bin/sh"; done'
# Its AllowUsers names someone else, and the only user with a key would then be asked about.
rm "$ssh_settings"
answer_script name-with-dot harden-ssh.sh '|||'
check name-with-dot "exit code 0" has_exit_code 0
check name-with-dot "it is the only one offered" shows "User 'First.Last' may log in, as the only one"
check name-with-dot "it may log in" file_has "$ssh_settings" "^AllowUsers First\.Last$"

#@ harden-ssh
reset_system
keep_default_ssh_settings
mkdir -p "$test_folder/root/home/root/.ssh"
echo "$public_key" > "$test_folder/root/home/root/.ssh/authorized_keys"

test_case "ask: harden, going back changes an answer"
answer_script back harden-ssh.sh '2222|$|3333||| |||'
check back "exit code 0" has_exit_code 0
check back "the new port counts" has_settings "$ssh_settings" 'Port 3333'
rm "$ssh_settings"

# The answers: the port, no passwords, and yes to root. Then twice back, and yes to passwords.
test_case "ask: harden, going back asks again for root when passwords are on"
answer_script back-root harden-ssh.sh '2222|n|y|$|$|y|| |||'
check back-root "exit code 0" has_exit_code 0
check back-root "the yes from before is not taken" \
    has_settings "$ssh_settings" 'PasswordAuthentication yes' 'PermitRootLogin no'

#@ harden-ssh
reset_system
keep_default_ssh_settings
write_old_ssh_settings 'Port 2200' 'PermitRootLogin yes' 'PasswordAuthentication yes' 'MaxAuthTries 6' \
    'AllowUsers me@192.0.2.5'
limit_warning="WARN.*address limit in your AllowUsers line is not kept: 'me@192\.0\.2\.5'"

test_case "old SSH settings file: with no, it stays and the clash is refused"
answer_script keep-file harden-ssh.sh '|||||'
check_ssh_not_changed keep-file
check keep-file "a line that can clash is in the table" shows "^2  *PermitRootLogin"
check keep-file "the banner is in the table too" shows "^6  *Banner"
check keep-file "the Include at the end is in the table" shows "^9  *Include"
check_row_notes old-file-notes "the notes say what can clash, what is lost, and that the Include is not at the top" \
    "$(printf '%s Can clash\n' 1 2 3 4 5)"$'\n6 Is lost with a reset\n9 Can clash, not at the top'
check keep-file "the port of the file stays" shows "SSH stays on port '2200'"
check keep-file "the error names the line and the option" \
    shows "ERROR.*line '2' of '$main_ssh_settings'.*--ssh-reset-config"
check keep-file "the file is as it was" cmp "$main_ssh_settings" "$test_folder/old-main-settings"
check keep-file "there is no copy" not compgen -G "$main_ssh_settings.*.bak"
check keep-file "no warning about the address limit" not shows "$limit_warning"

test_case "old SSH settings file: with yes, the default one comes back"
answer_script reset-file harden-ssh.sh 'y||||||'
check reset-file "exit code 0" has_exit_code 0
check reset-file "a warning that the address limit is not kept" shows "$limit_warning"
check reset-file "the default file is back" cmp "$main_ssh_settings" "$default_ssh_settings"
check reset-file "it has the mode of the old one" equals 0600 "$(file_mode "$main_ssh_settings")"
check reset-file "the old one is saved" cmp "$main_ssh_settings".*.bak "$test_folder/old-main-settings"
check reset-file "only root can read the copy" equals 0600 "$(file_mode "$main_ssh_settings".*.bak)"
check reset-file "the port of now is the default" shows "SSH port to use. Enter keeps the one it uses now \[2200\]: "
check reset-file "the old port, user and tries are kept" has_settings "$ssh_settings" 'Port 2200' 'AllowUsers me' 'MaxAuthTries 6'
check reset-file "the real sshd finds no error in the settings" "$STORE/bin/sshd" -t

#@ harden-ssh
reset_system
keep_default_ssh_settings
printf '%s\n' 'Port 2200' 'ListenAddress 192.0.2.1' "HostKey $test_folder/hostkey" 'Match User me' 'PubkeyAuthentication no' \
    > "$main_ssh_settings"

test_case "--ssh-reset-config: the default SSH settings file comes back without a question"
check_row_notes no-include-notes "the notes say that the Match block can clash, the address is lost and the Include is missing" \
    $'1 Can clash\n2 Is lost with a reset\n4 Can clash\n5 Can clash\n- Can clash, is missing'
run_script no-option harden-ssh.sh --ssh-port 2222 --user me
check_ssh_not_changed no-option
check no-option "the error about the missing Include names the option" shows "ERROR.*does not include.*--ssh-reset-config"
fake cp 'case $* in *.bak) echo part > "${@: -1}"; exit 1 ;; esac; exec "$STORE/tools/cp" "$@"'
run_script copy-fails harden-ssh.sh --ssh-port 2222 --user me --ssh-reset-config
check_ssh_not_changed copy-fails
check copy-fails "an error that the copy could not be saved" shows "ERROR.*Could not save '$main_ssh_settings'"
check copy-fails "no part of the copy is left" not compgen -G "$main_ssh_settings.*.bak"
check copy-fails "sshd_config is as it was" file_has "$main_ssh_settings" "^Port 2200$"
# The clock stands still, so the name of the copy is known. The cp that fails is still there.
fake date 'case $* in *_UTC) echo 27-Dec-2026_17-00-00_UTC ;; *) exec "$STORE/tools/date" "$@" ;; esac'
earlier_copy="$main_ssh_settings.27-Dec-2026_17-00-00_UTC.bak"
echo mine > "$earlier_copy"
run_script copy-exists harden-ssh.sh --ssh-port 2222 --user me --ssh-reset-config
check_ssh_not_changed copy-exists
check copy-exists "a file that was there before with the name of the copy stays" equals mine "$(cat "$earlier_copy")"
rm "$earlier_copy" "$test_folder"/bin/{cp,date}
run_script with-option harden-ssh.sh --ssh-port 2222 --user me --ssh-reset-config
check with-option "exit code 0" has_exit_code 0
check with-option "the address is in the table" shows "^2  *ListenAddress"
check with-option "the Match block is in the table" shows "^4  *Match"
check with-option "the missing Include is in the table" shows "^<none>  *Include"
check with-option "the default file is back" cmp "$main_ssh_settings" "$default_ssh_settings"
check with-option "the new port is set" file_has "$ssh_settings" "^Port 2222$"
run_script default-already harden-ssh.sh --ssh-port 2222 --user me --ssh-reset-config
check default-already "exit code 0" has_exit_code 0
check default-already "a line that it is the default already" shows "is the default file of this system already"
check default-already "there is still one copy" equals 1 "$(ls "$main_ssh_settings".*.bak | grep -c .)"

#@ harden-ssh
reset_system
keep_default_ssh_settings
run_script first harden-ssh.sh --ssh-port 2222 --user ubuntu
chmod 640 "$ssh_settings"
cp "$ssh_settings" "$test_folder/old-settings"
write_old_ssh_settings 'PermitRootLogin yes' 'AllowUsers ubuntu me@192.0.2.5'

# Usage: check_both_files_back RUN.
check_both_files_back() {
    check "$1" "the output says the old settings are back" shows "old settings are back"
    check "$1" "sshd_config is as it was before" cmp "$main_ssh_settings" "$test_folder/old-main-settings"
    check "$1" "sshd_config has its old mode" equals 0600 "$(file_mode "$main_ssh_settings")"
    check "$1" "the file of the script is as it was before" cmp "$ssh_settings" "$test_folder/old-settings"
    check "$1" "the file of the script has its old mode" equals 0640 "$(file_mode "$ssh_settings")"
}

test_case "a failure after the reset brings both SSH settings files back"
touch "$test_folder/flag.ssh-port-closed"
run_script reset-closed-port harden-ssh.sh --ssh-port 3333 --user me --ssh-reset-config
check reset-closed-port "exit code 1" has_exit_code 1
check reset-closed-port "with --user too, a warning names only the entry with an address" \
    shows "WARN.*address limit in your AllowUsers line is not kept: 'me@192\.0\.2\.5'"
check reset-closed-port "SSH restarts with the new settings, and again with the old ones" \
    equals 2 "$(grep -c "restart ssh.service" "$runs/reset-closed-port/calls")"
check_both_files_back reset-closed-port
fake sleep 'kill -INT "$PPID"'
answer_script reset-stopped harden-ssh.sh '|||' --ssh-port 3333 --user me --ssh-reset-config
check reset-stopped "exit code 130" has_exit_code 130
check_both_files_back reset-stopped
echo 'PasswordAuthentication yes' > "$test_folder/root/etc/ssh/sshd_config.d/00-first.conf"
run_script reset-refused harden-ssh.sh --ssh-port 3333 --user me --ssh-reset-config
check reset-refused "exit code 1" has_exit_code 1
check reset-refused "the error names the line of the other file" shows "ERROR.*line '1' of '.*/00-first.conf'"
check reset-refused "it does not suggest a reset" not shows "ERROR.*--ssh-reset-config"
check_both_files_back reset-refused

#@ harden-ssh
reset_system
write_old_ssh_settings 'PermitRootLogin yes' 'AllowUsers me'

test_case "old SSH settings file on a system without a default one"
answer_script no-default-file harden-ssh.sh '2222|||||'
check_ssh_not_changed no-default-file
check no-default-file "a line that can clash is in the table" shows "^1  *PermitRootLogin"
check no-default-file "the banner is in the table too" shows "^3  *Banner"
check_row_notes no-default-notes "the notes say what can clash and what can stay" \
    $'1 Can clash\n2 Can clash\n3 Can stay\n4 Can stay\n5 Can stay\n6 Can clash, not at the top'
check no-default-file "a warning with the lines to remove and the one to move" \
    shows "WARN.*Remove these lines by hand: '1', '2'\. Move line '6' to the top"
check no-default-file "a reset is not asked" not shows "back first?"
check no-default-file "the error does not name the option" not shows "--ssh-reset-config"
run_script no-default-option harden-ssh.sh --ssh-port 2222 --user me --ssh-reset-config
check_ssh_not_changed no-default-option
check no-default-option "an error that the system has no default file" shows "ERROR.*keeps no default '$main_ssh_settings'"
check no-default-option "the file is as it was" cmp "$main_ssh_settings" "$test_folder/old-main-settings"

#@ harden-ssh firewall proxmox-container
# That a run alone shows the warning is in the cases "harden works" and "firewall default".
reset_system
test_case "warnings for a logged-in user only in a run alone"
run_function alone shared/common.sh 'warn_alone "Keep this open."'
check alone "a script that runs by itself shows it" shows "\[WARN\].*Keep this open\."
FEBKOSQ8_STEP=1 run_function step shared/common.sh 'warn_alone "Keep this open."; echo done'
check step "a step in a new container goes on" shows "^done$"
check step "a step in a new container does not show it" not shows "Keep this open"
run_function session-alone shared/common.sh 'warn_session "Log in again."'
FEBKOSQ8_SETUP_STEPS=node run_function session-in-setup shared/common.sh 'verbose=1; warn_session "Log in again."; warn_alone "Sign in."'
check session-alone "a script that runs by itself shows a warning about the session" shows "\[WARN\].*Log in again\."
check session-in-setup "a step of setup-machine.sh has it as a debug line" shows "\[DEBUG\].*Log in again\."
check session-in-setup "a step of setup-machine.sh does not show it as a warning" not shows "\[WARN\].*Log in again"
check session-in-setup "a step of setup-machine.sh still shows another warning" shows "\[WARN\].*Sign in\."
for script_name in harden-ssh.sh firewall.sh; do
    check none "$script_name gives its warning about the open session this way" \
        file_has "$test_folder/scripts/$script_name" "^ *warn_session \"Keep this session open"
    check none "$script_name has it once" equals 1 "$(grep -c "Keep this session open" "$test_folder/scripts/$script_name")"
done
check none "the Proxmox script tells its steps" file_has "$test_folder/scripts/proxmox-container.sh" 'FEBKOSQ8_STEP=1 sh "$f"'

#@ firewall
reset_system
run_script default firewall.sh
default_state_file="$runs/default/state_file"

test_case "firewall default"
ssh_rule="ufw allow in on eth0 to any port 22 proto tcp comment fus: SSH over eth0 on port 22"
check default "exit code 0" has_exit_code 0
check default "the only rule is SSH over TCP on eth0, so none for Tailscale" \
    equals "allow in on eth0 to any port 22 proto tcp" "$(firewall_changes default)"
check default "SSH is allowed before the firewall turns on" called_before "$ssh_rule" "ufw --force enable"
check default "incoming is blocked before that" called_before "ufw default deny incoming" "ufw --force enable"
check default "outgoing is allowed before that" called_before "ufw default allow outgoing" "ufw --force enable"
check default "no other default is set" equals 2 "$(grep -c "^ufw default " "$runs/default/calls")"
check default "the firewall starts at boot" called "systemctl enable --quiet ufw.service"
check default "a warning to keep the session open" shows "\[WARN\].*Keep this session open"

test_case "state: one file per run, header and exit code"
check default "there is 1 state file" equals 1 "$(count_state_files "$state_folder" firewall)"
check default "it starts with the title, the version and the repository" \
    equals "Firewall setup"$'\n'"firewall.sh $(version_of firewall.sh)"$'\n'"https://github.com/febkosq8/utils-scripts" \
    "$(head -3 "$default_state_file")"
check default "it has the options, the user and the exit code" \
    has_settings "$default_state_file" "Args: <none>" "User: me" "Exit code: 0"
check default "it has the run time" state_file_has "^Run time: "
check default "it has the start in full UTC time" grep -Eq "^Start: $time_pattern$" "$default_state_file"
check default "it has the end in full UTC time" grep -Eq "^End: $time_pattern$" "$default_state_file"

test_case "state: folder 0700, file 0600"
check default "the folder has mode 0700" equals 0700 "$(file_mode "$state_folder")"
check default "the file has mode 0600" equals 0600 "$(file_mode "$(newest_state_file "$state_folder" firewall)")"

test_case "state: holds every line shown on screen"
check default "no line is missing" equals "" "$(grep -vxF -f "$default_state_file" "$runs/default/output")"

test_case "DEBUG only in the state file without --verbose"
check default "no DEBUG line on the screen" not shows "\[DEBUG\]"
check default "the result of a check is on the screen" shows "Check passed: running as root\."
check default "the start of a check is in the state file" state_file_has "\[DEBUG\] \[firewall\] Check '1' starts: "
check default "the end of a check is in the state file" state_file_has "\[DEBUG\] \[firewall\] Check '1' finished in "

test_case "machine checks: each one is shown, with start and end"
# Usage: second_check FILE. Prints the lines of the second check, with TIME for the time it took.
second_check() {
    without_time "$1" | grep -A2 "Check '2' starts" | sed -E "s/'$time_spent'/'TIME'/"
}
second_check_lines="[DEBUG] [firewall] Check '2' starts: is OpenSSH server installed.
[SUCCESS] [firewall] Check passed: OpenSSH server is installed.
[DEBUG] [firewall] Check '2' finished in 'TIME'."
run_script verbose firewall.sh --verbose
check verbose "exit code 0" has_exit_code 0
check verbose "4 checks pass" shows_times 4 "Check passed: "
check verbose "a line says so" shows "\[SUCCESS\] \[firewall\] All '4' checks passed\.$"
check verbose "check 2 has its start, result and end on the screen" \
    equals "$second_check_lines" "$(second_check "$runs/verbose/output")"
check verbose "and in the state file" equals "$second_check_lines" "$(second_check "$runs/verbose/state_file")"

#@ firewall
reset_system
test_case "state: failed run records the code"
run_script bad-interface firewall.sh --firewall-interface nope
last_line="\[ERROR\] \[core\] Failed after '[0-9ms ]*', exit code '1'\.$"
check bad-interface "exit code 1" has_exit_code 1
check bad-interface "there is 1 state file" equals 1 "$(count_state_files "$state_folder" firewall)"
check bad-interface "it has exit code 1" state_file_has "^Exit code: 1$"
check bad-interface "it has the error about the interface" state_file_has "\[ERROR\] \[firewall\] .*nope"
check bad-interface "it says that the run failed" state_file_has "$last_line"
check bad-interface "the screen says so in its last line" last_line_shows "$last_line"

test_case "machine checks: two failures are both shown"
own_fakes
rm "$test_folder/bin/sshd"
fake firewall-cmd ':'
# The first sentence of each line about the checks.
check_lines="[INFO] [firewall] Checking this machine ('proxmox').
[SUCCESS] [firewall] Check passed: running as root.
[ERROR] [firewall] Check failed: OpenSSH server is not installed.
[ERROR] [firewall] Check failed: firewalld is already running.
[SUCCESS] [firewall] Check passed: 'UFW' is installed.
[ERROR] [firewall] '2' of '4' checks failed."
run_script two-failures firewall.sh
run_script two-failures-no-file firewall.sh --no-state-file
for run_name in two-failures two-failures-no-file; do
    check "$run_name" "exit code 1" has_exit_code 1
    check "$run_name" "all 4 checks in their order, then the count" \
        equals "$check_lines" "$(without_time "$runs/$run_name/output" | grep -E "Check(ing| )|checks" | sed 's/\. .*/./')"
    check "$run_name" "no system command is called" not called_like .
done

#@ firewall
reset_system
own_state_folder="$test_folder/own-state-folder"

test_case "--state-dir puts the file there"
run_script own-folder firewall.sh --state-dir "$own_state_folder"
check own-folder "exit code 0" has_exit_code 0
check own-folder "the start shows the path of the file" \
    grep -Eq "^State file : $own_state_folder/$file_name_pattern-firewall\.log$" "$runs/own-folder/output"
check own-folder "that file is there" test -f "$runs/own-folder/state_file"
check own-folder "nothing else is in the folder" equals 1 "$(ls -A "$own_state_folder" | grep -c .)"
check own-folder "the folder has mode 0700" equals 0700 "$(file_mode "$own_state_folder")"
check own-folder "the default folder is not made" not test -e "$state_folder"
check own-folder "the end shows the path too" shows "State file: $own_state_folder/.*-firewall\.log"

test_case "--no-state-file leaves nothing"
run_script no-file firewall.sh --no-state-file
check no-file "exit code 0" has_exit_code 0
check no-file "right after the start, a line says that the run is not saved" \
    equals "[INFO] [core] This run is not saved to a local state file." \
    "$(without_time "$runs/no-file/output" | grep -A1 -xF "State file : <none>" | tail -1)"
check no-file "the last line has the run time" last_line_shows "\[SUCCESS\] \[core\] Finished in '[0-9ms ]*'\.$"
check no-file "there is no state folder" not test -e "$state_folder"
check no-file "there is none of the user either" not test -e "$test_folder/xdg"

# The runs above show that both options work in a whole run. The rest is in state_start, which comes before all other work.
start_state='load_lines= shared_files='$'\n''state_start'

test_case "--no-state-file with --state-dir is refused"
unused_folder="$test_folder/unused-folder"
run_function no-file-first firewall.sh "$start_state --no-state-file --state-dir '$unused_folder'"
run_function no-file-last firewall.sh "$start_state --state-dir '$unused_folder' --no-state-file"
for run_name in no-file-first no-file-last; do
    check "$run_name" "exit code 1" has_exit_code 1
    check "$run_name" "one error" shows_times 1 "\[ERROR\]"
    check "$run_name" "it says that the two cannot go together" \
        shows "\[ERROR\] \[core\] --no-state-file and --state-dir cannot be used together"
done
check none "the given folder is not made" not test -e "$unused_folder"
check none "the default folder is not made" not test -e "$state_folder"

test_case "--no-state-file as a value is not the switch"
run_function switch-as-value firewall.sh "$start_state --firewall-allow-ports --no-state-file"
check switch-as-value "there is a state file" equals 1 "$(count_state_files "$state_folder" firewall)"

test_case "--state-dir that cannot be written fails"
: > "$test_folder/plain-file"
run_function not-a-folder firewall.sh "$start_state --state-dir '$test_folder/plain-file/folder'; echo The script goes on."
check not-a-folder "exit code 1" has_exit_code 1
check not-a-folder "an error that it cannot write there" shows "\[ERROR\] \[core\] Cannot write state files to "
check not-a-folder "the script stops" not shows "The script goes on"

test_case "--state-dir keeps the mode of a folder that is there"
open_folder="$test_folder/open-folder"
mkdir "$open_folder"
chmod 1777 "$open_folder"
run_function open-folder firewall.sh "$start_state --state-dir '$open_folder'"
check open-folder "exit code 0" has_exit_code 0
check open-folder "the folder still has mode 1777" equals 1777 "$(file_mode "$open_folder")"
check open-folder "the file has mode 0600" equals 0600 "$(file_mode "$(newest_state_file "$open_folder" firewall)")"

#@ firewall
reset_system
test_case "state: 11th file leaves the 10 newest by time"
mkdir -p "$state_folder"
# Half of the names have the form of older versions, with the script first. They count for the same 10.
for day in 01 02 03 04 05; do
    : > "$state_folder/firewall-$day-Jan-2020_00-00-00_UTC.log"
    touch -t "202001${day}0000" "$state_folder/firewall-$day-Jan-2020_00-00-00_UTC.log"
done
for day in 06 07 08 09 10; do
    : > "$state_folder/$day-Jan-2020_00-00-00_UTC-firewall.log"
    touch -t "202001${day}0000" "$state_folder/$day-Jan-2020_00-00-00_UTC-firewall.log"
done
# The oldest by its name, and one of the newest by its time.
touch -t 202001200000 "$state_folder/firewall-01-Jan-2020_00-00-00_UTC.log"
# Older than all of them, but not of this script.
other_files="firewall-answers.txt my-firewall-01-Jan-2019_00-00-00_UTC.log 01-Jan-2019_00-00-00_UTC-my-firewall.log
01-Jan-2019_00-00-00_UTC-firewall-more.log"
for file_name in $other_files; do
    : > "$state_folder/$file_name"
    touch -t 201901010000 "$state_folder/$file_name"
done
run_function eleventh firewall.sh 'load_lines= shared_files='$'\n''state_start'
check eleventh "exit code 0" has_exit_code 0
check eleventh "6 files with the new name are left" equals 6 "$(count_state_files "$state_folder" firewall)"
check eleventh "4 files with the old name are left" equals 4 "$(ls "$state_folder" | grep -Ec "^firewall-$file_name_pattern\.log$")"
check eleventh "the one with the oldest time is gone" not test -e "$state_folder/firewall-02-Jan-2020_00-00-00_UTC.log"
check eleventh "the one with only an old name stays" test -e "$state_folder/firewall-01-Jan-2020_00-00-00_UTC.log"
for file_name in $other_files; do
    check eleventh "a file that is not of this script stays: $file_name" test -e "$state_folder/$file_name"
done

#@ firewall
reset_system
test_case "firewall tailscale, before the sign-in"
# Tailscale is installed, and its interface is not there yet.
fake tailscale ':'
run_script not-signed-in firewall.sh --firewall-forward-tailscale
check not-signed-in "exit code 0" has_exit_code 0
check not-signed-in "SSH is open on eth0 and on Tailscale, and Tailscale is forwarded to eth0" \
    equals "allow in on eth0 to any port 22 proto tcp
allow in on tailscale0 to any port 22 proto tcp
route allow in on tailscale0 out on eth0" "$(firewall_changes not-signed-in)"

#@ firewall
reset_system
test_case "firewall --firewall-allow-ports"
run_script given-ports firewall.sh --firewall-allow-ports 80,443,22,51820/udp,80
check given-ports "exit code 0" has_exit_code 0
check given-ports "one rule for each port, and no second one for the SSH port" \
    equals "allow in on eth0 to any port 22 proto tcp
allow in on eth0 to any port 80 proto tcp
allow in on eth0 to any port 443 proto tcp
allow in on eth0 to any port 51820 proto udp" "$(firewall_changes given-ports)"

test_case "firewall --firewall-allow-ports, bad ports are refused"
run_script bad-port firewall.sh --firewall-allow-ports 80,abc
check bad-port "exit code 1" has_exit_code 1
check bad-port "an error that names the port" shows "ERROR.*Not a port: 'abc'\."
check bad-port "UFW is not called" not called_like ufw
run_function bad-ports shared/questions.sh '
    for given_ports in 0 65536 443/tcp 80, 80,,443 "80, 443"; do
        echo "Given <$given_ports>: $(check_ports "$given_ports")"
    done'
check bad-ports "port 0" shows "^Given <0>: Not a port: '0'\."
check bad-ports "a port over 65535" shows "^Given <65536>: Not a port: '65536'\."
check bad-ports "a port with /tcp" shows "^Given <443/tcp>: Not a port: '443/tcp'\."
check bad-ports "a comma at the end" shows "^Given <80,>: Not a port: ''\."
check bad-ports "two commas" shows "^Given <80,,443>: Not a port: ''\."
check bad-ports "a space" shows "^Given <80, 443>: Not a port: ' 443'\."

#@ firewall
reset_system
test_case "firewall removes its old rules only"
add_firewall_rule 'allow in on eth1 to any port 2222 proto tcp' 'fus: SSH over eth1 on port 2222'
add_firewall_rule 'allow in on eth0 to any port 22 proto tcp' 'fus: SSH over eth0 on port 22'
add_firewall_rule 'allow in on eth0 to any port 80 proto tcp' 'fus: Extra port 80/tcp over eth0'
add_firewall_rule 'allow in on eth0 to any port 443 proto tcp' 'fus: Extra port 443/tcp over eth0'
add_firewall_rule 'allow in on eth0 to any port 51820 proto udp' 'fus: Extra port 51820/udp over eth0'
add_firewall_rule 'allow 80/tcp' 'web'
add_firewall_rule 'route allow in on tailscale0 out on eth9' 'fus: Forward Tailscale to eth9'
run_script old-rules firewall.sh --firewall-interface eth0 --firewall-allow-ports 443
check old-rules "exit code 0" has_exit_code 0
check old-rules "the new rules come first, then only the old rules of the script that are not wanted now go" \
    equals "allow in on eth0 to any port 22 proto tcp
allow in on eth0 to any port 443 proto tcp
delete allow in on eth1 to any port 2222 proto tcp
delete allow in on eth0 to any port 80 proto tcp
delete allow in on eth0 to any port 51820 proto udp
route delete allow in on tailscale0 out on eth9" "$(firewall_changes old-rules)"

reset_system
test_case "firewall: rules made by hand stay"
# The first four look like rules of the script, by their note or by what they open. Only the one for eth9 is one.
add_firewall_rule 'allow in on eth1 to any port 2222 proto tcp' 'SSH over my own rule'
add_firewall_rule 'allow in on eth1 to any port 2223 proto tcp' 'my fus: SSH over eth1'
add_firewall_rule 'limit in on eth0 to any port 22 proto tcp' 'SSH over eth0 on port 22'
add_firewall_rule 'allow in on eth0 to any port 443 proto tcp'
add_firewall_rule 'allow in on eth1 to any port 80 proto tcp' 'web'
add_firewall_rule 'allow in on eth0 to any port 80 proto udp' 'web'
add_firewall_rule 'allow in on eth9 to any port 22 proto tcp' 'fus: SSH over eth9 on port 22'
run_script rules-by-hand firewall.sh --firewall-interface eth0 --firewall-allow-ports 80,443
check rules-by-hand "exit code 0" has_exit_code 0
check rules-by-hand "port 80 is added, as the ones by hand are for another interface or protocol, and only the marked rule goes" \
    equals "allow in on eth0 to any port 80 proto tcp
delete allow in on eth9 to any port 22 proto tcp" "$(firewall_changes rules-by-hand)"
check rules-by-hand "a line for each of the 2 rules that are there already" \
    shows_times 2 "INFO.*Your own rule .* It stays as it is"
check rules-by-hand "one is the rule for SSH" shows "Your own rule 'limit in on eth0 to any port 22 proto tcp' is there"

#@ firewall
reset_system
touch "$test_folder/flag.firewall-on"
add_firewall_rule 'allow in on eth1 to any port 22 proto tcp' 'fus: SSH over eth1 on port 22'
add_firewall_rule 'allow in on nope0 to any port 22 proto tcp' 'fus: SSH over nope0 on port 22'

test_case "firewall: a rerun with --defaults keeps the interfaces of the earlier run"
run_script defaults-rerun firewall.sh --defaults
check defaults-rerun "exit code 0" has_exit_code 0
check defaults-rerun "eth1 stays open, eth0 stays closed, and only the rule of an interface that is gone goes" \
    equals "delete allow in on nope0 to any port 22 proto tcp" "$(firewall_changes defaults-rerun)"

# Only eth1 starts ticked, so the two numbers tick eth0 and untick eth1.
test_case "ask: firewall, numbers on a simple terminal"
TERM=dumb answer_script numbers firewall.sh '9|1 2||'
check numbers "exit code 0" has_exit_code 0
check numbers "an error for number 9" shows "ERROR.*numbers from 1 to '2'"
check numbers "eth0 is open now, and the rule of eth1 is gone" \
    equals "allow in on eth0 to any port 22 proto tcp
delete allow in on eth1 to any port 22 proto tcp
delete allow in on nope0 to any port 22 proto tcp" "$(firewall_changes numbers)"

#@ firewall
# The earlier run opened SSH and two ports on eth1 only. The rule for SSH on eth0 is made by hand.
reset_system
touch "$test_folder/flag.tailscale" "$test_folder/flag.firewall-on"
add_firewall_rule 'allow in on eth0 to any port 22 proto tcp'
add_firewall_rule 'allow in on eth1 to any port 22 proto tcp' 'fus: SSH over eth1 on port 22'
add_firewall_rule 'allow in on eth1 to any port 5432 proto tcp' 'fus: Extra port 5432/tcp over eth1'
add_firewall_rule 'allow in on eth1 to any port 51820 proto udp' 'fus: Extra port 51820/udp over eth1'
add_firewall_rule 'route allow in on tailscale0 out on eth0' 'fus: Forward Tailscale to eth0'
# Tailscale's own firewall rules are off, so the script asks about the forwarding.
fake tailscale 'echo "{ \"AdvertiseRoutes\": [ \"192.0.2.0/24\" ], \"NetfilterMode\": 0 }"'

test_case "ask: firewall, Enter on a rerun opens nothing new"
answer_script only-enter firewall.sh '||'
check only-enter "exit code 0" has_exit_code 0
rules_that_stay="allow in on eth1 to any port 5432 proto tcp
allow in on eth1 to any port 51820 proto udp"
check only-enter "eth1 and its ports stay, eth0 and tailscale0 get nothing, and no rule goes, also not the one for forwarding" \
    equals "$rules_that_stay" "$(firewall_changes only-enter)"

test_case "firewall: --defaults on a rerun opens and closes nothing"
run_script with-defaults firewall.sh --defaults
check with-defaults "exit code 0" has_exit_code 0
check with-defaults "it does the same as Enter on each question" equals "$rules_that_stay" "$(firewall_changes with-defaults)"
check with-defaults "your own rule is counted and named" \
    shows "UFW rules of your own: '1'\. They all stay: 'allow in on eth0 to any port 22 proto tcp'\."

test_case "ask: firewall, none clears the ports"
answer_script none firewall.sh '|none|n'
check none "exit code 0" has_exit_code 0
check none "only SSH on eth1 stays" \
    equals "delete allow in on eth1 to any port 5432 proto tcp
delete allow in on eth1 to any port 51820 proto udp
route delete allow in on tailscale0 out on eth0" "$(firewall_changes none)"

test_case "ask: firewall, going back changes an answer"
answer_script back firewall.sh '|80|$|none|n'
check back "exit code 0" has_exit_code 0
check back "it does the same as none at first" equals "$(firewall_changes none)" "$(firewall_changes back)"

# What starts ticked comes from one function. The run with only Enter above shows that the script uses it.
test_case "firewall: which interfaces the rules open now"
run_function open-now firewall.sh '
    ssh_ports=22
    echo "A limit for SSH next to an extra port of the script: $(open_interfaces <<EOF
ufw limit in on eth0 to any port 22 proto tcp
ufw allow in on eth1 to any port 5432 proto tcp comment '"'fus: Extra port 5432/tcp over eth1'"'
EOF
    )."
    echo "A note like ours, without our mark: $(open_interfaces <<EOF
ufw allow in on eth0 to any port 22 proto tcp comment '"'SSH over my own rule'"'
ufw allow in on eth1 to any port 5432 proto tcp comment '"'fus: Extra port 5432/tcp over eth1'"'
EOF
    )."
    echo "A list of ports, one network and UDP: $(open_interfaces <<EOF
ufw allow in on eth1 to any port 80,20:22 proto tcp comment '"'mine'"'
ufw allow in on eth0 from 192.0.2.0/24 to any port 22 proto tcp
ufw allow in on eth0 to any port 22 proto udp
EOF
    )."'
check open-now "an SSH rule by hand counts, and an extra port does not" shows "^A limit for SSH .*: eth0\.$"
check open-now "a note that starts with 'SSH over' but has no mark is a rule by hand too" shows "^A note like ours, .*: eth0\.$"
check open-now "a range with the SSH port counts, and a rule for one network or for UDP does not" shows "^A list of ports.*: eth1\.$"

#@ harden-ssh common
reset_system
touch "$test_folder/flag.firewall-on"
# Each line is a rule, or two with a semicolon between them.
rules="limit 22/tcp
allow OpenSSH
allow SSH
allow 22/tcp;ufw deny 22
allow 22,80/tcp
allow log 20:25/tcp
allow 22
allow in on eth0 to any port 22 proto tcp comment 'mine'
allow in on eth0 log to any app OpenSSH
allow from 192.0.2.0/24 to any port 22
allow 22/udp
allow 222/tcp
allow 80/tcp comment 'not 22/tcp'
deny 22/tcp
deny 22;ufw allow 22/tcp
allow out 22/tcp
allow from any port 22 to any port 80 proto tcp
route allow in on eth0 to any port 22 proto tcp
allow in on tailscale0"
export rules
test_case "port_is_open: every form of a UFW rule"
run_function each-rule shared/common.sh '
    printf "%s\n" "$rules" | while IFS= read -r rule; do
        echo "ufw $rule" | tr ";" "\n" > "$TEST_FOLDER/flag.firewall-rules"
        if port_is_open 22; then echo "yes: $rule"; else echo "no ($port_closed_by): $rule"; fi
    done'
check each-rule "the first 10 open port 22, and the others do not" \
    equals "$(printf '%s\n' "$rules" | sed -e '1,10s/^/yes: /' -e '11,$s/^/no (ufw): /')" "$(cat "$runs/each-rule/output")"

test_case "port_is_open: UFW off, and firewalld"
rm "$test_folder/flag.firewall-on"
fake firewall-cmd 'case $* in *--state | *=ssh | *=2222/tcp) ;; *) exit 1 ;; esac'
run_function firewalld shared/common.sh '
    for port in 22 2222 80; do
        if port_is_open "$port"; then echo "$port: yes"; else echo "$port: no ($port_closed_by)"; fi
    done'
check firewalld "a service or a port opens it" equals "22: yes"$'\n'"2222: yes"$'\n'"80: no (firewalld)" "$(cat "$runs/firewalld/output")"
fake firewall-cmd 'exit 1'
run_function no-firewall shared/common.sh 'port_is_open 80; echo "80: yes"'
check no-firewall "no firewall blocks nothing" shows "^80: yes$"

#@ firewall
reset_system
test_case "ask: firewall, the only interface is not asked"
fake ip '
    case "$*" in
        "route show default") echo "default via 192.0.2.1 dev eth0" ;;
        "-br addr show") echo "eth0 UP 192.0.2.5/24" ;;
        *tailscale0) exit 1 ;;
    esac'
answer_script one-interface firewall.sh ''
check one-interface "exit code 0" has_exit_code 0
check one-interface "a line says why" shows "SSH is allowed on 'eth0', the only network interface"
check one-interface "SSH is open there" called_like "^ufw allow in on eth0 to any port 22 "

#@ firewall
reset_system
touch "$test_folder/flag.tailscale"
fake tailscale 'echo "{ \"AdvertiseRoutes\": [ \"192.0.2.0/24\" ], \"NetfilterMode\": 0 }"'
NO_COLOR='' answer_script with-color firewall.sh ' |80,abc|80|dawda|y'

test_case "ask: firewall, unticked with keys"
check with-color "exit code 0" has_exit_code 0
check with-color "an error for a bad port" shows "ERROR.*Not a port: 'abc'"
check with-color "an error for a bad yes or no" shows "ERROR.*y for yes"
check with-color "with Tailscale's own rules off and a shared network it asks, and no is the default" \
    shows "Add an allow rule to let Tailscale devices through the firewall? .* are off, so sharing networks needs it (y/N)"
check with-color "nothing opens on eth0, port 80 opens on Tailscale, and Tailscale is forwarded" \
    equals "allow in on tailscale0 to any port 22 proto tcp
allow in on tailscale0 to any port 80 proto tcp
route allow in on tailscale0 out on eth0" "$(firewall_changes with-color)"

test_case "color: on a terminal"
color_off="$escape\[0m"
color_arrow="$escape\[1m$escape\[36m==>$color_off $escape\[1m"
check with-color "a dim time and a blue INFO" \
    shows "$escape\[2m\[.* UTC\]$color_off $escape\[34m\[INFO\]$color_off \[firewall\] [A-Za-z]"
check with-color "a green SUCCESS" shows "$escape\[32m\[SUCCESS\]$color_off \["
check with-color "a cyan RUN" shows "$escape\[36m\[RUN\]$color_off \[firewall\] ufw"
check with-color "a cyan pointer in a list" shows "^$escape\[36m  >$color_off \["
check with-color "a cyan tick" shows "\[$escape\[36mx$color_off\]"
check with-color "a header in a color of its own" shows "^        $escape\[1m$escape\[35m[A-Z].*$color_off$"
check with-color "an arrow and a bold title for a list" shows "${color_arrow}Network interfaces to allow SSH on$color_off$"
check with-color "an arrow and a bold text for a question" shows "${color_arrow}Ports .*$color_off: "
check with-color "dim keys below a list" shows "^$escape\[2m\[Up/Down\] .* Accept   \[[$]\] Back$color_off$"
check with-color "the list is drawn again in its place after a key" shows "$escape\[[0-9]*A"
check with-color "no color in the state file" not state_file_has "$escape"
check with-color "no arrow in the state file" not state_file_has "==>"

test_case "color: none with NO_COLOR or in a pipe, unless told to"
answer_function no-color shared/questions.sh '' 'log "A line."; ask "Ports to open" "" check_anything'
check no-color "the arrow is there without color" shows "^==> Ports to open: "
check no-color "no color with NO_COLOR" not shows "$escape\[[0-9;]*m"
print_line='load_lines= shared_files='$'\n''state_start; log "A line."'
run_function in-pipe firewall.sh "$print_line"
check in-pipe "a plain line in a pipe" shows "UTC\] \[INFO\] \[firewall\] A line\.$"
check in-pipe "no color in a pipe" not shows "$escape"
FEBKOSQ8_COLOR=1 run_function told-to firewall.sh "$print_line"
check told-to "color in a pipe when a script is told to" shows "$escape\[34m\[INFO\]$color_off \[firewall\] A line\.$"
check told-to "a plain line in its state file" state_file_has "UTC\] \[INFO\] \[firewall\] A line\.$"
check told-to "no color in its state file" not state_file_has "$escape"

#@ firewall
reset_system
test_case "ask: Ctrl-C in a table puts the terminal back"
answer_script stopped-in-table firewall.sh $'\x03'
check stopped-in-table "exit code 130" has_exit_code 130
check stopped-in-table "a line says Ctrl-C" shows "\[WARN\] \[core\] You stopped this with Ctrl-C after '[0-9ms ]*'\.$"
check stopped-in-table "no line says Failed" not shows Failed
check stopped-in-table "the terminal has its old settings" shows "^TTY SAME"
check stopped-in-table "the cursor is there again" shows "$escape\[?25h"
check stopped-in-table "UFW only showed its rules and its state" \
    equals "" "$(grep ufw "$runs/stopped-in-table/calls" | grep -vxF -e "ufw show added" -e "ufw status verbose")"

#@ fail2ban firewall
# Rocky gets EPEL from its own package, RHEL has none and uses the web address, and Fedora does not need it.
use_system rocky dnf
os_release="$test_folder/root/etc/os-release"
echo 'VERSION_ID="9.5"' >> "$os_release"
rm "$test_folder"/bin/ufw*

# Usage: installed RUN. Prints the installs of a run.
installed() {
    grep "^dnf install" "$runs/$1/calls"
}

test_case "fail2ban and EPEL"
run_script fail2ban-on-rocky fail2ban.sh
check fail2ban-on-rocky "exit code 0" has_exit_code 0
check fail2ban-on-rocky "EPEL comes before Fail2Ban" equals "dnf install -y epel-release
dnf install -y fail2ban-server nftables python3-systemd" "$(installed fail2ban-on-rocky)"

test_case "firewall and EPEL"
run_script firewall-on-rocky firewall.sh
check firewall-on-rocky "EPEL comes before UFW" equals "dnf install -y epel-release
dnf install -y ufw" "$(installed firewall-on-rocky)"

test_case "EPEL on RHEL and Fedora"
fake dnf 'echo "dnf $*" >> "$TEST_FOLDER/calls"; [ "$*" != "install -y epel-release" ]'
printf 'ID=rhel\nVERSION_ID="9.5"\n' > "$os_release"
run_function epel-on-rhel shared/common.sh enable_epel
check epel-on-rhel "exit code 0" has_exit_code 0
check epel-on-rhel "RHEL gets it from the web address when there is no package" equals "dnf install -y epel-release
dnf install -y https://dl.fedoraproject.org/pub/epel/epel-release-latest-9.noarch.rpm" "$(installed epel-on-rhel)"
printf 'ID=fedora\nVERSION_ID="43"\n' > "$os_release"
run_function epel-on-fedora shared/common.sh enable_epel
check epel-on-fedora "exit code 0" has_exit_code 0
check epel-on-fedora "nothing is installed on Fedora" equals "" "$(installed epel-on-fedora)"

#@ fail2ban
reset_system

test_case "fail2ban default"
run_script default fail2ban.sh
check default "exit code 0" has_exit_code 0
check default "all 7 settings are in the file" has_settings "$fail2ban_settings" 'enabled = true' 'port = 22' 'backend = systemd' \
    'bantime = 1h' 'findtime = 10m' 'maxretry = 3' 'banaction = nftables-multiport'
check default "no address is on the list to never ban, as nobody chose one" not file_has "$fail2ban_settings" "ignoreip"
check default "the result says so" shows "SUCCESS.*Never banned: <none>$"
check default "the file has our header" has_header "$fail2ban_settings" "Fail2Ban settings for SSH"
check default "Fail2Ban starts at boot" called "systemctl enable --quiet fail2ban"
check default "Fail2Ban starts now" called "systemctl restart fail2ban"

test_case "fail2ban with options"
run_script with-options fail2ban.sh --fail2ban-never-ban 192.168.1.0/24 --fail2ban-never-ban fd00::/8 \
    --fail2ban-ban-after-failed-logins 5 --fail2ban-ban-duration 7d
check with-options "exit code 0" has_exit_code 0
check with-options "only the two given ranges are never banned" \
    has_settings "$fail2ban_settings" 'ignoreip = 192.168.1.0/24 fd00::/8'
check with-options "a ban of 7 days after 5 failed logins, still counted within 10 minutes" \
    has_settings "$fail2ban_settings" 'bantime = 7d' 'findtime = 10m' 'maxretry = 5'

test_case "fail2ban and the Tailscale option"
run_script tailscale-on fail2ban.sh --fail2ban-never-ban-tailscale
check tailscale-on "both Tailscale ranges come on top of the addresses of before" \
    has_settings "$fail2ban_settings" 'ignoreip = 100.64.0.0/10 fd7a:115c:a1e0::/48 192.168.1.0/24 fd00::/8'
run_script tailscale-kept fail2ban.sh --defaults
check tailscale-kept "a rerun keeps the choice" \
    has_settings "$fail2ban_settings" 'ignoreip = 100.64.0.0/10 fd7a:115c:a1e0::/48 192.168.1.0/24 fd00::/8'
run_script tailscale-off fail2ban.sh --defaults --no-fail2ban-never-ban-tailscale
check tailscale-off "the option with no takes them off, and the others stay" \
    has_settings "$fail2ban_settings" 'ignoreip = 192.168.1.0/24 fd00::/8'
run_script tailscale-clash fail2ban.sh --fail2ban-never-ban-tailscale --no-fail2ban-never-ban-tailscale
check tailscale-clash "exit code 1" has_exit_code 1
check tailscale-clash "both together are an error" shows "ERROR.*cannot be used together"

# One full run for each option shows that a bad value stops the script. The other values only need the function for them.
test_case "fail2ban bad values"
run_script bad-address fail2ban.sh --fail2ban-never-ban abc
check bad-address "exit code 1" has_exit_code 1
check bad-address "an error that names the address" shows "ERROR.*Not an address or range: 'abc'\."
run_script bad-failed-logins fail2ban.sh --fail2ban-ban-after-failed-logins 0
check bad-failed-logins "exit code 1" has_exit_code 1
check bad-failed-logins "an error that names the number" shows "ERROR.*Not a number of failed logins: '0'\."
run_script bad-duration fail2ban.sh --fail2ban-ban-duration 1w
check bad-duration "exit code 1" has_exit_code 1
check bad-duration "an error that names the ban time" shows "ERROR.*Not a ban time: '1w'\."
run_function bad-values fail2ban.sh '
    for address in 01.2.3.4 999.999.999.999/999 10.0.0.0/33 fd00::/129 1::2::3; do
        check_addresses "192.168.1.5 $address"
    done
    check_failed_logins 2.5
    check_failed_logins x
    check_duration 1
    check_duration 0h'
for address in 01.2.3.4 999.999.999.999/999 10.0.0.0/33 fd00::/129 1::2::3; do
    check bad-values "$address is refused" shows "^Not an address or range: '$address'\."
done
check bad-values "2.5 failed logins are refused" shows "^Not a number of failed logins: '2\.5'\."
check bad-values "x failed logins are refused" shows "^Not a number of failed logins: 'x'\."
check bad-values "a ban time without a unit is refused" shows "^Not a ban time: '1'\."
check bad-values "a ban time of 0 hours is refused" shows "^Not a ban time: '0h'\."

#@ fail2ban
reset_system
test_case "fail2ban bad config undone"
fake fail2ban-client '[ "$1" != -t ]'
run_script rejected fail2ban.sh
check rejected "exit code 1" has_exit_code 1
check rejected "the settings file is gone after Fail2Ban rejects it" not test -f "$fail2ban_settings"

test_case "fail2ban failed restart undone"
fake fail2ban-client ''
mkdir -p "${fail2ban_settings%/*}"
printf '[sshd]\nmaxretry = 4\n' > "$fail2ban_settings"
# Fail2Ban does not start with 9 failed logins.
fake systemctl '
    echo "systemctl $*" >> "$TEST_FOLDER/calls"
    [ "$*" != "restart fail2ban" ] || ! grep -q "maxretry = 9" "$TEST_FOLDER/root/etc/fail2ban/jail.d/zz-sshd.local"'
run_script not-started fail2ban.sh --defaults --fail2ban-ban-after-failed-logins 9
check not-started "exit code 1" has_exit_code 1
check not-started "the old file is back" equals $'[sshd]\nmaxretry = 4' "$(cat "$fail2ban_settings")"
check not-started "Fail2Ban starts again with it" equals 2 "$(grep -c "restart fail2ban" "$runs/not-started/calls")"
check not-started "an error says so" shows "ERROR.*The old settings are back, and Fail2Ban runs with them"
fake systemctl '[ "$*" != "restart fail2ban" ]'
run_script never-started fail2ban.sh --defaults
check never-started "an error says when it does not start with the old ones either" shows "ERROR.*not start with them either"

#@ fail2ban
reset_system

test_case "ask: Ctrl-C at a question"
answer_script stopped fail2ban.sh $'\x03'
check stopped "exit code 130" has_exit_code 130
check stopped "no settings are written" not test -e "$fail2ban_settings"
check stopped "the state file has exit code 130" state_file_has "^Exit code: 130$"
check stopped "the state file says Ctrl-C" state_file_has "\[WARN\] \[core\] You stopped this with Ctrl-C after '[0-9ms ]*'\.$"
check stopped "the state file does not say Failed" not state_file_has Failed
check stopped "the screen does not either" not shows Failed

test_case "ask: fail2ban"
answer_script typed fail2ban.sh '192.0.2.7 192.0.2.7|0|5|2h'
check typed "exit code 0" has_exit_code 0
check typed "an error for 0 failed logins" shows "ERROR.*Not a number of failed logins: '0'\."
check typed "the address that was typed twice is on the ignore line once" \
    has_settings "$fail2ban_settings" 'ignoreip = 192.0.2.7'
check typed "the other two answers are in the settings" has_settings "$fail2ban_settings" 'maxretry = 5' 'bantime = 2h'

test_case "ask: fail2ban, a rerun"
typed_settings=$(cat "$fail2ban_settings")
answer_script only-enter fail2ban.sh '||'
check only-enter "only Enter changes nothing" equals "$typed_settings" "$(cat "$fail2ban_settings")"
answer_script no-addresses fail2ban.sh 'none||'
check no-addresses "none clears the addresses" not file_has "$fail2ban_settings" "192.0.2.7"
check no-addresses "the failed logins stay" has_settings "$fail2ban_settings" 'maxretry = 5'

test_case "ask: fail2ban, going back changes an answer"
answer_script back fail2ban.sh '192.0.2.8|4|$|6|3h'
check back "exit code 0" has_exit_code 0
check back "the first answer stays and the new ones count" \
    has_settings "$fail2ban_settings" 'ignoreip = 192.0.2.8' 'maxretry = 6' 'bantime = 3h'

if [ "$is_bsd" = 0 ]; then
    test_case "ask: fail2ban, started in the background by sudo"
    LIKE_SUDO=1 answer_script background fail2ban.sh '192.0.2.9|$|192.0.2.10|7|4h'
    check background "exit code 0" has_exit_code 0
    check background "the answers are in the settings" \
        has_settings "$fail2ban_settings" 'ignoreip = 192.0.2.10' 'maxretry = 7' 'bantime = 4h'
    check background "the terminal is as it was" shows "^TTY SAME$"
fi

#@ tailscale
reset_system
fake tailscale 'echo "tailscale $*" >> "$TEST_FOLDER/calls"; [ "$1" != status ]'

test_case "tailscale"
touch "$test_folder/flag.firewall-on"
FEBKOSQ8_SETUP_STEPS='tailscale firewall' run_script firewall-later tailscale.sh --defaults
run_script sign-in tailscale.sh --tailscale-routes 10.0.0.0/24,fd00::/64 --tailscale-exit-node
check sign-in "exit code 0" has_exit_code 0
check sign-in "both routes are set after the sign-in" \
    called_before "tailscale up" "tailscale set --advertise-routes=10.0.0.0/24,fd00::/64"
check sign-in "the file for forwarding has our marks" \
    has_header "$test_folder/root/etc/sysctl.d/99-tailscale.conf" "network forwarding for Tailscale"
check sign-in "it turns on both kinds" has_settings "$test_folder/root/etc/sysctl.d/99-tailscale.conf" \
    'net.ipv4.ip_forward = 1' 'net.ipv6.conf.all.forwarding = 1'
check sign-in "with UFW on and no rule, it says to run firewall.sh" shows "WARN.*Run firewall.sh next"
echo 'ufw allow in on tailscale0 to any port 22 proto tcp' > "$test_folder/flag.firewall-rules"
run_script rule-there tailscale.sh --defaults
rm "$test_folder/flag.firewall-on" "$test_folder/flag.firewall-rules"
run_script firewall-off tailscale.sh --defaults
for quiet_run in firewall-later rule-there firewall-off; do
    check "$quiet_run" "$quiet_run: exit code 0" has_exit_code 0
    check "$quiet_run" "$quiet_run: no word about firewall.sh" not shows "Run firewall.sh next"
done

test_case "tailscale --tailscale-sign-in-later"
run_script sign-in-later tailscale.sh --defaults --tailscale-sign-in-later --tailscale-routes 10.0.0.0/24 --tailscale-accept-routes
later_command="sudo sh -c 'tailscale up && tailscale set --accept-dns=true --accept-routes=true --advertise-routes=10.0.0.0/24"
later_command="$later_command && tailscale set --auto-update=true'"
check sign-in-later "exit code 0" has_exit_code 0
check sign-in-later "the service starts" called "systemctl enable --now tailscaled"
check sign-in-later "Tailscale is only asked for its status" \
    equals "tailscale status" "$(grep "^tailscale" "$runs/sign-in-later/calls")"
check sign-in-later "the command for later has every setting, after the sign-in" \
    grep -qF "$later_command" "$runs/sign-in-later/output"
check sign-in-later "no word about firewall.sh" not shows "firewall.sh"

test_case "tailscale: a forwarding file of your own gets one copy"
forwarding_file=$test_folder/root/etc/sysctl.d/99-tailscale.conf
echo '# mine' > "$forwarding_file"
run_script own-forwarding tailscale.sh --defaults --tailscale-exit-node
run_script own-forwarding-again tailscale.sh --defaults --tailscale-exit-node
check own-forwarding "the log says where" shows "WARN.*Old '.*/99-tailscale.conf' saved as '.*_UTC.bak'"
check own-forwarding-again "the copy has your text" equals '# mine' "$(cat "$forwarding_file".*_UTC.bak)"

#@ tailscale
reset_system

test_case "ask: tailscale, slow copy"
# A slow copy to the state file must not let a question overtake what was printed before it. A tee that starts late does that, as on a
# busy computer.
fake tee "$real_sleep 0.3; exec $STORE/tools/tee \"\$@\""
fake tailscale 'echo "tailscale $*" >> "$TEST_FOLDER/calls"'
tick_every_row=$' \e[B \e[B '
answer_script slow-copy tailscale.sh "$tick_every_row|10.0.0.0/33|10.0.0.0/24,fd00::/129|10.0.0.0/24"
check slow-copy "exit code 0" has_exit_code 0
check slow-copy "an error for the bad IPv4 range" shows_times 1 "ERROR.*range: '10\.0\.0\.0/33'\."
check slow-copy "an error for the bad IPv6 range" shows_times 1 "ERROR.*range: 'fd00::/129'\."
check slow-copy "the typed network is shared" called "tailscale set --advertise-routes=10.0.0.0/24"
check slow-copy "it is an exit node" called "tailscale set --advertise-exit-node=true"
check slow-copy "it uses shared networks" called "tailscale set --accept-routes=true"

#@ tailscale
reset_system
fake ip 'printf "%s\n" "192.0.2.0/25 dev eth0" "172.17.0.0/16 dev docker0" "192.0.2.128/25 dev eth1"'
fake tailscale 'echo "tailscale $*" >> "$TEST_FOLDER/calls"'

test_case "ask: tailscale, a new device"
PTY_COLUMNS=80 answer_script new-enter tailscale.sh ''
check new-enter "exit code 0" has_exit_code 0
check new-enter "each network has a row that fits, without a tick" \
    shows "^ *> \[ \] Share '192.0.2.0/25' (--advertise-routes)  *Other devices reach it$"
check new-enter "the exit node has its flag on the same line" \
    shows "\[ \] Exit node (--advertise-exit-node)  *Others go online here$"
check new-enter "the use of shared networks has its flag on the same line" \
    shows "\[ \] Use shared networks (--accept-routes)  *Use what others share$"
check new-enter "the network of Docker has no row" not shows "Share '172.17.0.0/16'"
check new-enter "Enter alone turns nothing on" not called_like "routes=\|exit-node"
answer_script new-network tailscale.sh $'\e[B '
check new-network "only the ticked network is shared" called "tailscale set --advertise-routes=192.0.2.128/25"
check new-network "it is no exit node" not called_like "exit-node"
tick_second_and_other=$'\e[B \e[B '
answer_script new-other tailscale.sh "$tick_second_and_other|198.51.100.0/24,192.0.2.128/25"
check new-other "the typed networks come behind the ticked one, each once" \
    called "tailscale set --advertise-routes=192.0.2.128/25,198.51.100.0/24"

test_case "ask: tailscale, going back changes an answer"
untick_other=$'\e[B\e[B '
answer_script back tailscale.sh "$tick_second_and_other|\$|$untick_other"
check back "exit code 0" has_exit_code 0
check back "only the ticked network is shared" called "tailscale set --advertise-routes=192.0.2.128/25"

test_case "ask: tailscale, an option leaves its row out"
answer_script routes-option tailscale.sh '' --tailscale-routes 198.51.100.0/24
check routes-option "it says where the networks are from" shows "Networks to share: '198.51.100.0/24', from --tailscale-routes"
check routes-option "no row for a network" not shows "\] Share "
check routes-option "the exit node has its row" shows "\[ \] Exit node"
check routes-option "the network of the option is shared" called "tailscale set --advertise-routes=198.51.100.0/24"
answer_script all-options tailscale.sh '' --tailscale-routes 198.51.100.0/24 --tailscale-exit-node --tailscale-accept-routes
check all-options "exit code 0" has_exit_code 0
check all-options "no table" not shows "What else should Tailscale do"

#@ tailscale
reset_system

test_case "ask: tailscale, what is on starts ticked"
fake ip 'echo "198.51.100.0/24 dev eth0"'
fake tailscale '
    echo "tailscale $*" >> "$TEST_FOLDER/calls"
    [ "$1" != debug ] || cat <<EOF
{
	"RouteAll": true,
	"AdvertiseRoutes": [
		"192.0.2.0/24",
		"0.0.0.0/0",
		"::/0"
	],
	"Hostname": "a"
}
EOF'
answer_script only-enter tailscale.sh ''
check only-enter "exit code 0" has_exit_code 0
check only-enter "the network that is not shared has no tick" shows "\[ \] Share '198.51.100.0/24'"
check only-enter "the shared network has a tick" shows "\[x\] Share '192.0.2.0/24'"
check only-enter "the exit node has a tick" shows "\[x\] Exit node"
check only-enter "the use of shared networks has a tick" shows "\[x\] Use shared networks"
check only-enter "Enter keeps the network" called "tailscale set --advertise-routes=192.0.2.0/24"
check only-enter "Enter keeps the exit node" called "tailscale set --advertise-exit-node=true"
answer_script nothing-ticked tailscale.sh c
check nothing-ticked "exit code 0" has_exit_code 0
check nothing-ticked "the network is not shared anymore" called "tailscale set --advertise-routes="
check nothing-ticked "it is no exit node anymore" called "tailscale set --advertise-exit-node=false"
check nothing-ticked "it does not use shared networks anymore" called "tailscale set --accept-routes=false"
untick_exit_node=$'\e[B\e[B\e[B '
answer_script no-exit-node tailscale.sh "$untick_exit_node"
check no-exit-node "the network is set again after the exit node is off" \
    called_before "tailscale set --advertise-exit-node=false" "tailscale set --advertise-routes=192.0.2.0/24"
check no-exit-node "the use of shared networks stays on" not called "tailscale set --accept-routes=false"
untick_network=$'\e[B '
answer_script no-network tailscale.sh "$untick_network"
check no-network "the exit node is set again after the network is off" \
    called_before "tailscale set --advertise-routes=" "tailscale set --advertise-exit-node=true"
answer_script options-given tailscale.sh c --tailscale-exit-node --tailscale-accept-routes
check options-given "what an option turned on does not go off" not called_like "=false"
run_script no-questions tailscale.sh --defaults
check no-questions "nothing goes off without questions" not called_like "routes=\|exit-node"

#@ cloudflared
reset_system
test_case "cloudflared"
mkdir -p "$test_folder/root/usr/share/keyrings" "$test_folder/root/etc/apt/sources.list.d"
run_script default cloudflared.sh
check default "exit code 0" has_exit_code 0
check default "the package source has our header" \
    has_header "$test_folder/root/etc/apt/sources.list.d/cloudflared.list" "Cloudflare package source"

#@ remote-desktop
# An earlier run opened the port on eth9, and the user has a session file.
reset_system
fake xfce4-session ':'
touch "$test_folder/flag.firewall-on"
add_firewall_rule 'allow in on eth9 to any port 3389 proto tcp' 'fus: Remote Desktop over eth9'
add_firewall_rule 'allow in on eth0 to any port 3389 proto tcp' 'fus: Remote Desktop over eth0'
session_file="$test_folder/root/home/me/.xsession"
echo mine > "$session_file"
chmod 700 "$session_file"
watch_root
run_script on-eth0 remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0

test_case "rdp opens TCP on one interface only"
check on-eth0 "exit code 0" has_exit_code 0
check on-eth0 "port 3389 opens on eth0, and only the old rule for eth9 goes" \
    equals "allow in on eth0 to any port 3389 proto tcp
delete allow in on eth9 to any port 3389 proto tcp" "$(firewall_changes on-eth0)"
check on-eth0 "the new rule has the mark of the scripts" \
    called "ufw allow in on eth0 to any port 3389 proto tcp comment fus: Remote Desktop over eth0"

test_case "rdp: the session file is written as the user"
check on-eth0 "it starts Xfce" file_has "$session_file" "exec xfce4-session"
check on-eth0 "it has mode 0755" equals 0755 "$(file_mode "$session_file")"
check on-eth0 "the old one is kept" equals mine "$(cat "$session_file".*.bak)"
check on-eth0 "root itself touches neither" not test -s "$test_folder/root-writes"
check on-eth0 "it has our header" has_header "$session_file" "Remote Desktop session"

test_case "rdp: a session file of an earlier version gets no copy"
printf '%s\n' '#!/bin/sh' '# Written by remote-desktop.sh from https://github.com/febkosq8/utils-scripts' \
    '# Running it again for this user replaces this file.' \
    'unset DBUS_SESSION_BUS_ADDRESS' 'unset XDG_RUNTIME_DIR' 'exec xfce4-session' > "$session_file"
run_script earlier-version remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0
check earlier-version "exit code 0" has_exit_code 0
check earlier-version "the only copy is the one of before" equals mine "$(cat "$session_file".*.bak)"
check earlier-version "the file has the new header" has_header "$session_file" "Remote Desktop session"

#@ remote-desktop
use_system arch pacman
fake gnome-session ':'
fake gnome-shell 'echo "GNOME Shell 49.1"'

test_case "rdp stops on Arch, with the firewall off and with GNOME 49"
run_script three-problems remote-desktop.sh --user me --remote-desktop-session gnome --remote-desktop-interface eth0
check three-problems "exit code 1" has_exit_code 1
check three-problems "a failed check names UFW" shows "Check failed: UFW must be on"
check three-problems "a failed check says that xRDP can open no desktop" \
    shows "Check failed: no desktop was found that xRDP can open"
check three-problems "a failed check names the AUR" shows "Check failed: .*AUR"
check three-problems "each of the three counts" shows "'3' of '4' checks failed"
check three-problems "nothing is installed" not called_like "^pacman"

test_case "rdp and the GNOME version"
run_function gnome-49 remote-desktop.sh 'echo "Problem: <$(check_desktop gnome)>"'
check gnome-49 "GNOME 49 is refused" shows "^Problem: <xRDP cannot open GNOME 49 or newer\."
fake gnome-shell 'echo "GNOME Shell 48.4"'
run_function gnome-48 remote-desktop.sh 'echo "Problem: <$(check_desktop gnome)>"'
check gnome-48 "GNOME 48 is fine" shows "^Problem: <>$"

#@ remote-desktop
reset_system
fake xfce4-session ':'

test_case "rdp refuses a firewall that is off or allows incoming"
run_script firewall-off remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0
fake ufw 'echo "ufw $*" >> "$TEST_FOLDER/calls"; [ "$1" != status ] || echo "Default: allow (incoming), allow (outgoing)"'
run_script incoming-allowed remote-desktop.sh --user me --remote-desktop-session xfce --remote-desktop-interface eth0
for run_name in firewall-off incoming-allowed; do
    check "$run_name" "exit code 1" has_exit_code 1
    check "$run_name" "the failed check names UFW" shows "Check failed: UFW must be on"
    check "$run_name" "no port opens" equals "" "$(firewall_changes "$run_name")"
    check "$run_name" "nothing is installed" not called_like apt-get
done

test_case "ask: rdp, answers that are known are not asked"
fake ufw 'echo "ufw $*" >> "$TEST_FOLDER/calls"
    case $1 in
        status) echo "Default: deny (incoming), allow (outgoing)" ;;
        show) cat "$TEST_FOLDER/flag.firewall-rules" ;;
    esac'
add_firewall_rule 'allow in on eth0 to any port 3389 proto tcp' 'fus: Remote Desktop over eth0'
answer_script only-enter remote-desktop.sh '' --user me
check only-enter "exit code 0" has_exit_code 0
check only-enter "the only desktop is not asked" shows "Desktop to open: xfce. There is no other choice"
check only-enter "Enter keeps the interface of the earlier run" called_like "allow in on eth0 to any port 3389"

# The rows are xfce and gnome.
test_case "ask: rdp, going back changes an answer"
fake gnome-session ':'
fake gnome-shell 'echo "GNOME Shell 48.4"'
TERM=dumb answer_script back remote-desktop.sh '1|$|2|' --user me
check back "exit code 0" has_exit_code 0
check back "the new desktop counts" file_has "$test_folder/root/home/me/.xsession" gnome

#@ add-keys
reset_system
test_case "add-keys: a rerun changes only the time, other keys kept"
authorized_keys="$test_folder/root/home/me/.ssh/authorized_keys"
printf 'ssh-ed25519 AAAAone one\nssh-ed25519 AAAAtwo two\n' > "$test_folder/keys"
echo 'ssh-rsa AAAAown own' > "$authorized_keys"
run_script first add-keys.sh
check first "exit code 0" has_exit_code 0
echo 'ssh-rsa AAAAlate late' >> "$authorized_keys"
make_older "$authorized_keys" "$test_folder/keys-before"
run_script rerun add-keys.sh
check rerun "exit code 0" has_exit_code 0
check rerun "only the time of the last sync is new" only_time_moved "$authorized_keys" "$test_folder/keys-before"
check rerun "all 4 keys are there" equals 4 "$(grep -c "^ssh-.* AAAA" "$authorized_keys")"
check rerun "the file has mode 0600" equals 0600 "$(file_mode "$authorized_keys")"

test_case "add-keys: a signal leaves no file behind"
mkdir "$test_folder/temporary"
cp "$authorized_keys" "$test_folder/keys-before"
# Right before the new file takes the place of the old one, and then during the download.
fake mv 'kill -TERM "$PPID"; exit 1'
TMPDIR=$test_folder/temporary run_script stopped-at-end add-keys.sh
rm "$test_folder/bin/mv" "$test_folder/bin/mv.fake"
fake curl 'kill -TERM $$'
TMPDIR=$test_folder/temporary run_script stopped-at-start add-keys.sh
for run_name in stopped-at-end stopped-at-start; do check "$run_name" "$run_name: exit code 143" has_exit_code 143; done
check none "the SSH folder has only the key file" equals authorized_keys "$(ls -A "$test_folder/root/home/me/.ssh")"
check none "the key file is as before" cmp "$test_folder/keys-before" "$authorized_keys"
check none "no temporary file is left" equals '' "$(ls -A "$test_folder/temporary")"

#@ add-keys
# The folder that the link leads to can refuse a chmod (flag.no-chmod) or a new file (flag.no-new-file).
reset_system
link_authorized_keys
fake chmod 'case $*:$(ls "$TEST_FOLDER") in *root/priv/*flag.no-chmod*) exit 1 ;; esac; exec "$STORE/tools/chmod" "$@"'
fake mktemp 'case $*:$(ls "$TEST_FOLDER") in *root/priv/*flag.no-new-file*) exit 1 ;; esac; exec "$STORE/tools/mktemp" "$@"'

# Usage: check_link_kept RUN.
check_link_kept() {
    check "$1" "exit code 0" has_exit_code 0
    check "$1" "authorized_keys is still a link" test -L "$authorized_keys"
    check "$1" "your own key comes first in the file it leads to" equals "ssh-rsa AAAAown own" "$(head -1 "$linked_file")"
    check "$1" "the new key is there too" equals 2 "$(grep -c "^ssh-" "$linked_file")"
    check "$1" "no other file is left in the SSH folder" equals authorized_keys "$(ls -A "$ssh_folder")"
    check "$1" "nor in the folder of the file" equals authorized_keys "$(ls -A "$test_folder/root/priv")"
}

for refused in nothing no-chmod no-new-file; do
    test_case "add-keys: a link stays a link ($refused refused)"
    [ "$refused" = nothing ] || touch "$test_folder/flag.$refused"
    echo 'ssh-rsa AAAAown own' > "$linked_file"
    run_script "$refused-first" add-keys.sh
    check_link_kept "$refused-first"
    run_script "$refused-rerun" add-keys.sh
    check_link_kept "$refused-rerun"
done

#@ add-keys
reset_system
link_authorized_keys

# Usage: check_link_refused RUN REASON. Nothing is changed, and the error has the reason.
check_link_refused() {
    check "$1" "exit code 1" has_exit_code 1
    check "$1" "an error that says why" shows "ERROR.*$2"
    check "$1" "authorized_keys is still a link" test -L "$authorized_keys"
    check "$1" "the file has your own key only" equals "ssh-rsa AAAAown own" "$(cat "$linked_file")"
    check "$1" "no other file is left" equals authorized_keys "$(ls -A "$ssh_folder")"
}

test_case "add-keys: a write that fails halfway is undone"
fake mktemp 'case $* in *root/priv/*) exit 1 ;; esac; exec "$STORE/tools/mktemp" "$@"'
fake cat '! grep -q "^# fus: SSH keys - end" "$1" || { echo half; exit 1; }; exec "$STORE/tools/cat" "$@"'
run_script half-write add-keys.sh
rm "$test_folder/bin/cat" "$test_folder/bin/cat.fake"
check_link_refused half-write "It is as it was before"

test_case "add-keys: a link to a file of another user is refused"
fake ls '
    case $* in
        "-ldn "*root/priv/*) echo "-rw------- 1 4321 0 0 Dec 25 12:00 x" ;;
        *) exec "$STORE/tools/ls" "$@" ;;
    esac'
run_script other-owner add-keys.sh
rm "$test_folder/bin/ls" "$test_folder/bin/ls.fake"
check_link_refused other-owner "belongs to another user"

mkdir "$test_folder/root/folder"
chmod 755 "$ssh_folder"
for target in nothing folder; do
    test_case "add-keys: a link that leads to $target is refused"
    rm "$authorized_keys"
    ln -s "$test_folder/root/$target" "$authorized_keys"
    run_script "link-to-$target" add-keys.sh
    check_link_refused "link-to-$target" "is a link that "
    check "link-to-$target" "the SSH folder keeps its mode" equals 0755 "$(file_mode "$ssh_folder")"
    check "link-to-$target" "no file is made at the end of the link" not test -f "$test_folder/root/$target"
done
