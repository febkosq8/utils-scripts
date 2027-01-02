#!/bin/bash
# Test cases: harden-ssh.sh and fail2ban.sh start from what is in force on a machine that was set up by hand.
# See network.sh for how these files work.

ssh_settings="$test_folder/root/etc/ssh/sshd_config.d/00-harden-ssh.conf"
main_ssh_settings="$test_folder/root/etc/ssh/sshd_config"
default_ssh_settings="$test_folder/root/usr/share/openssh/sshd_config"
fail2ban_settings="$test_folder/root/etc/fail2ban/jail.d/zz-sshd.local"
jail_local="$test_folder/root/etc/fail2ban/jail.local"

# As on Debian and Ubuntu: the system keeps a copy of its default SSH settings file.
keep_default_ssh_settings() {
    mkdir -p "${default_ssh_settings%/*}"
    cp "$main_ssh_settings" "$default_ssh_settings"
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

# Usage: check_ssh_refused RUN "TEXT" PATTERN. The run stops with an error that matches, and changes nothing.
check_ssh_refused() {
    check "$1" "exit code 1" has_exit_code 1
    check "$1" "$2" shows "ERROR.*$3"
    check "$1" "SSH does not restart" not called_like restart
}

# Usage: fake_fail2ban_get FAILED_LOGINS BAN_TIME TIME_WINDOW. A service that runs, with its addresses as Fail2Ban 1.1.0 draws them,
# and one of them twice.
fake_fail2ban_get() {
    fake fail2ban-client '
        case $* in
            "get sshd ignoreip")
                echo "These IP addresses/networks are ignored:"
                printf "%s\n" "|- 127.0.0.0/8" "|- ::1" "|- 192.0.2.0/24" "|- 192.0.2.0/24" "\`- vpn.example.com" ;;
            "get sshd maxretry") echo '"$1"' ;;
            "get sshd bantime") echo '"$2"' ;;
            "get sshd findtime") echo '"$3"' ;;
        esac'
}

#@ harden-ssh
reset_system
keep_default_ssh_settings
printf '%s\n' 'Port 2222' 'MaxAuthTries=5' 'DisableForwarding yes' > "$test_folder/root/etc/ssh/sshd_config.d/10-mine.conf"
# In another file, this name would stop the run, as the user could still log in later.
echo 'AllowUsers me ubuntu Old.Name' > "$ssh_settings"

test_case "SSH now: --defaults keeps what was set by hand"
run_script by-hand harden-ssh.sh --defaults
check by-hand "exit code 0" has_exit_code 0
check by-hand "users, tries and forwarding are the ones of now" has_settings "$ssh_settings" 'AllowUsers me ubuntu' \
    'MaxAuthTries 5' 'DisableForwarding yes' 'X11Forwarding no'
check by-hand "the port of now is kept" shows "SSH uses port '2222'"
check by-hand "a warning names the user without a key" shows "WARN.*without an SSH key: 'Old\.Name'"
check by-hand "root and password login are off" has_settings "$ssh_settings" 'PermitRootLogin no' 'PasswordAuthentication no'

#@ harden-ssh
reset_system
keep_default_ssh_settings

test_case "SSH now: a file of the package does not count"
run_script new-system harden-ssh.sh --defaults --ssh-port 2222 --user me
check new-system "exit code 0" has_exit_code 0
check new-system "tries and X11 forwarding are the usual ones" has_settings "$ssh_settings" 'MaxAuthTries 3' 'X11Forwarding no'

test_case "SSH now: --defaults keeps what an earlier run set"
run_script own-options harden-ssh.sh --defaults --ssh-port 2222 --user me --ssh-max-login-tries 7 --ssh-allow-x11-forwarding
make_older "$ssh_settings" "$test_folder/earlier-settings"
run_script own-rerun harden-ssh.sh --defaults
check own-rerun "exit code 0" has_exit_code 0
check own-rerun "only the time of the last sync is new" only_time_moved "$ssh_settings" "$test_folder/earlier-settings"
check own-rerun "SSH restarts all the same, as another file can be new" called_like "restart ssh.service"

test_case "SSH now: --defaults does not take the address limit off a user"
sed 's/^AllowUsers .*/AllowUsers me@192.0.2.5/' "$test_folder/earlier-settings" > "$ssh_settings"
cp "$ssh_settings" "$test_folder/limit-settings"
run_script own-limit harden-ssh.sh --defaults
check_ssh_refused own-limit "an error that names the entry" "address limit.*'me@192\.0\.2\.5'"
check own-limit "the settings file is as it was" cmp "$ssh_settings" "$test_folder/limit-settings"

#@ harden-ssh
test_case "SSH now: --defaults stops when port or users cannot be told"
reset_system
echo 'AllowUsers me' >> "$main_ssh_settings"
run_script no-port harden-ssh.sh --defaults
check_ssh_refused no-port "an error that asks for the port" "Give the SSH port"
run_script no-listed-user harden-ssh.sh --defaults --ssh-port 2222 --ssh-allow-password-login
check no-listed-user "with a port, the user of now is kept" file_has "$ssh_settings" "^AllowUsers me$"
rm "$ssh_settings"
printf '%s\n' 'Port 2200' >> "$main_ssh_settings"
printf '%s\n' 'Port 2222' > "$ssh_settings"
run_script two-ports harden-ssh.sh --defaults
check_ssh_refused two-ports "two ports in use: an error that asks for one" "Give the SSH port"

reset_system
SUDO_USER=me run_script no-users harden-ssh.sh --defaults --ssh-port 2222
check_ssh_refused no-users "without AllowUsers, an error that asks for the users" "Choose at least one user"

#@ harden-ssh
reset_system
keep_default_ssh_settings
printf '%s\n' 'Port 2200' 'ListenAddress 192.0.2.1' 'MaxAuthTries 20' 'X11Forwarding yes' 'AllowUsers u*' \
    'KbdInteractiveAuthentication yes' "HostKey $test_folder/hostkey" > "$main_ssh_settings"
# This one is in the default file too, so only the line of someone's own file counts.
echo 'X11Forwarding yes' > "$test_folder/root/etc/ssh/sshd_config.d/10-mine.conf"

test_case "SSH now: a reset carries the values over"
answer_script reset-by-hand harden-ssh.sh 'y|||||'
check reset-by-hand "exit code 0" has_exit_code 0
check reset-by-hand "the default file is back" cmp "$main_ssh_settings" "$default_ssh_settings"
check reset-by-hand "all values of the old file are kept, with the user that fits u*" has_settings "$ssh_settings" 'Port 2200' \
    'MaxAuthTries 20' 'X11Forwarding yes' 'DisableForwarding no' 'AllowUsers ubuntu'
check reset-by-hand "a line says that 20 tries stay" shows "INFO.*Login tries per connection stay at '20'"
check reset-by-hand "a warning about the lost address" shows "WARN.*reset drops 'ListenAddress 192\.0\.2\.1'"
check reset-by-hand "the password question shows keyboard-interactive login" \
    shows "Allow logins with a password?.*Keyboard-interactive login.*is on now"

#@ harden-ssh
reset_system
keep_default_ssh_settings

test_case "SSH now: a user who is refused now does not get in"
printf '%s\n' 'Port 2222' 'AllowUsers *' 'DenyUsers ubuntu' > "$ssh_settings"
run_script refused-name harden-ssh.sh --defaults
check refused-name "exit code 0" has_exit_code 0
check refused-name "the user in DenyUsers is left out" file_has "$ssh_settings" "^AllowUsers me$"
check refused-name "a line names that user" shows "INFO.*DenyUsers.*'ubuntu'"
printf '%s\n' 'Port 2222' 'AllowUsers *' 'DenyUsers u*' 'DenyGroups staff' 'AllowGroups nosuch' > "$ssh_settings"
cp "$ssh_settings" "$test_folder/refusing-settings"
run_script refused-pattern harden-ssh.sh --defaults
check_ssh_refused refused-pattern "an error that names all three lines" \
    "'DenyUsers u\*' (line '3' of .*'DenyGroups staff' (line '4' of .*'AllowGroups nosuch' (line '5' of "
check refused-pattern "the settings file is as it was" cmp "$ssh_settings" "$test_folder/refusing-settings"
rm "$ssh_settings"
printf '%s\n' 'Port 2222' 'AllowUsers me ubuntu' 'DenyUsers ubuntu@192.0.2.0/24' "HostKey $test_folder/hostkey" > "$main_ssh_settings"
run_script refused-reset harden-ssh.sh --defaults --ssh-reset-config
check_ssh_refused refused-reset "a reset stops too" "'DenyUsers ubuntu@192\.0\.2\.0/24'"
SUDO_USER=ubuntu answer_script refused-asked harden-ssh.sh '|| |||' --ssh-reset-config
check refused-asked "exit code 0" has_exit_code 0
check refused-asked "with questions, a warning names the line" shows "WARN.*'DenyUsers ubuntu@192\.0\.2\.0/24'"
check refused-asked "nobody starts ticked, so only the picked user may log in" file_has "$ssh_settings" "^AllowUsers me$"

#@ harden-ssh
reset_system
mkdir -p "$test_folder/root/home/root/.ssh"
echo "$public_key" > "$test_folder/root/home/root/.ssh/authorized_keys"

test_case "SSH now: root runs it and loses the login, with a warning"
run_script with-root harden-ssh.sh --ssh-port 2222 --user me --ssh-allow-root-login
check with-root "no warning while root can still log in" not shows "WARN.*You run this as"
run_script without-root harden-ssh.sh --defaults
check without-root "exit code 0" has_exit_code 0
check without-root "root login goes off" file_has "$ssh_settings" "^PermitRootLogin no$"
check without-root "a warning says so" shows "WARN.*You run this as 'root', who will not be able to log in over SSH"
run_script root-off harden-ssh.sh --defaults
check root-off "no warning when root could not log in before either" not shows "WARN.*You run this as"

#@ harden-ssh
reset_system
printf '%s\n' 'Port 2222' 'AllowUsers *' > "$ssh_settings"

test_case "SSH now: the one who calls sudo is not in the list of users, as with LDAP"
SUDO_USER=directory-user run_script directory-user harden-ssh.sh --defaults
check directory-user "exit code 0" has_exit_code 0
check directory-user "a warning names them" shows "WARN.*You run this as 'directory-user', who will not be able to log in over SSH"

#@ harden-ssh
reset_system
printf '%s\n' 'Port 2222' 'AllowUsers ubuntu' > "$ssh_settings"
: > "$test_folder/root/home/ubuntu/.ssh/authorized_keys"

test_case "SSH now: the only user with a key is asked about when AllowUsers does not name them"
answer_script new-only-user harden-ssh.sh '|| |||'
check new-only-user "exit code 0" has_exit_code 0
check new-only-user "the list shows me, without a tick" shows "\[ \] me "
check new-only-user "me is not picked without a question" not shows "as the only one"

#@ fail2ban
reset_system
fake_fail2ban_get 5 172800 3600
printf '[DEFAULT]\nmaxretry = 5\n' > "$jail_local"

test_case "Fail2Ban now: --defaults keeps what is in force"
run_script running fail2ban.sh --defaults
check running "exit code 0" has_exit_code 0
check running "the addresses stay, also a host name" \
    has_settings "$fail2ban_settings" 'ignoreip = vpn.example.com 127.0.0.0/8 ::1 192.0.2.0/24'
check running "a line names the host name" shows "INFO.*These stay.*'vpn\.example\.com'"
check running "the rest stays, with units" has_settings "$fail2ban_settings" 'maxretry = 5' 'bantime = 2d' 'findtime = 1h'

test_case "Fail2Ban now: the questions start from it"
answer_script running-asked fail2ban.sh '||'
check running-asked "exit code 0" has_exit_code 0
check running-asked "the ban time is shown in days" shows "Ban time.* \[2d\]: "
check running-asked "the addresses of now are the default" shows "never ban.* \[127\.0\.0\.0/8 ::1 192\.0\.2\.0/24\]: "

test_case "Fail2Ban now: a ban without an end stays"
fake_fail2ban_get 5 -1 600
run_script permanent fail2ban.sh --defaults
check permanent "exit code 0" has_exit_code 0
check permanent "it is in the settings" has_settings "$fail2ban_settings" 'bantime = -1'
check permanent "a line says so" shows "INFO.*ban time stays at '-1'"
run_script permanent-option fail2ban.sh --defaults --fail2ban-ban-duration 1h
check permanent-option "the option wins" has_settings "$fail2ban_settings" 'bantime = 1h'

#@ fail2ban
reset_system
test_case "Fail2Ban now: the values of the package do not count"
fake_fail2ban_get 5 600 600
run_script package-values fail2ban.sh --defaults
check package-values "exit code 0" has_exit_code 0
check package-values "the usual values are used" has_settings "$fail2ban_settings" 'maxretry = 3' 'bantime = 1h' 'findtime = 10m'

test_case "Fail2Ban now: the service is off, so its files are read"
rm "$fail2ban_settings"
fake fail2ban-client '
    case $1 in
        get) echo "Failed to access socket path" >&2; exit 255 ;;
        -d) printf "%s\n" "['"'set', 'syslogsocket', 'auto'"']" "['"'add', 'sshd', 'systemd'"']" "['"'set', 'sshd', 'maxretry', 4"']" \
            "['"'set', 'sshd', 'findtime', '1d'"']" "['"'set', 'sshd', 'bantime', '1w'"']" \
            "['"'set', 'sshd', 'addignoreip', '127.0.0.1/8', '192.0.2.7'"']" "['"'set', 'other', 'maxretry', 9"']" ;;
    esac'
run_script service-off fail2ban.sh --defaults
check service-off "exit code 0" has_exit_code 0
check service-off "all of them are kept" has_settings "$fail2ban_settings" 'maxretry = 4' 'bantime = 1w' 'findtime = 1d'
check service-off "the addresses stay in the user's own file only, so that one counts" not file_has "$fail2ban_settings" ignoreip
check service-off "the result names them" shows "SUCCESS.*Never banned: 127\.0\.0\.1/8 192\.0\.2\.7$"

#@ fail2ban
reset_system
fake_from_file fail2ban-client
mkdir -p "${fail2ban_settings%/*}"
printf '[DEFAULT]\nignoreip = 127.0.0.1/8 192.0.2.7\n' > "$jail_local"

# Usage: older_settings ADDRESS... Our settings file, as version 1.10.1 wrote it.
older_settings() {
    printf '%s\n' '# fus: Fail2Ban settings for SSH' '# Managed by fus: https://github.com/febkosq8/utils-scripts @ v1.10.1' \
        '[sshd]' 'enabled = true' "ignoreip = 127.0.0.1/8 ::1 100.64.0.0/10${*:+ $*}" > "$fail2ban_settings"
}

test_case "Fail2Ban now: who clears the addresses of their own file gets an empty line, which a rerun keeps"
answer_script cleared fail2ban.sh 'none||'
check cleared "exit code 0" has_exit_code 0
check cleared "the line is empty" has_settings "$fail2ban_settings" 'ignoreip ='
run_script still-cleared fail2ban.sh --defaults
check still-cleared "it still is" has_settings "$fail2ban_settings" 'ignoreip ='

test_case "Fail2Ban now: the addresses that an older version added are nobody's choice"
older_settings 192.0.2.9
run_script older-own-file fail2ban.sh --defaults
check older-own-file "the one that the user's own file has too stays, and so does the one they added" \
    has_settings "$fail2ban_settings" 'ignoreip = 192.0.2.9 127.0.0.1/8'
older_settings
run_script older-alone fail2ban.sh --defaults
check older-alone "without one that they added, the user's own file counts" not file_has "$fail2ban_settings" ignoreip
check older-alone "the result has both addresses of that file" shows "SUCCESS.*Never banned: 127\.0\.0\.1/8 192\.0\.2\.7$"
older_settings $'\n    192.0.2.9'
run_script older-two-lines fail2ban.sh --defaults
check older-two-lines "one that they added on a second line stays too" \
    has_settings "$fail2ban_settings" 'ignoreip = 192.0.2.9 127.0.0.1/8'

test_case "Fail2Ban now: addresses that the user wrote in our file stay, however they are written"
printf '[sshd]\nignoreip = 192.0.2.10\n    192.0.2.11\n' > "$fail2ban_settings"
run_script by-hand-two-lines fail2ban.sh --defaults
check by-hand-two-lines "both lines count" has_settings "$fail2ban_settings" 'ignoreip = 192.0.2.10 192.0.2.11'
printf '[sshd]\nignoreip=192.0.2.10,192.0.2.11\n' > "$fail2ban_settings"
run_script by-hand-no-spaces fail2ban.sh --defaults
check by-hand-no-spaces "a line without spaces counts" has_settings "$fail2ban_settings" 'ignoreip = 192.0.2.10 192.0.2.11'
printf '[sshd]\nignoreip: 192.0.2.10\n    192.0.2.11\n' > "$fail2ban_settings"
fake fail2ban-client ''
run_script by-hand-not-read fail2ban.sh --defaults
check by-hand-not-read "both lines count too when Fail2Ban cannot read its files" \
    has_settings "$fail2ban_settings" 'ignoreip = 192.0.2.10 192.0.2.11'

#@ fail2ban
reset_system
fake tailscale ''
mkdir -p "${fail2ban_settings%/*}"
printf '# fus: Fail2Ban settings for SSH\nignoreip = 127.0.0.1/8 ::1 100.64.0.0/10 192.0.2.7\n' > "$fail2ban_settings"

test_case "ask: Fail2Ban and Tailscale devices"
answer_script after-older fail2ban.sh '|||'
check after-older "exit code 0" has_exit_code 0
check after-older "the default is no, also after an older version" shows "Never ban your Tailscale devices?.*(y/N): "
check after-older "only the address of the user stays" has_settings "$fail2ban_settings" 'ignoreip = 192.0.2.7'
answer_script chosen fail2ban.sh '|y||'
check chosen "a yes adds both Tailscale ranges" \
    has_settings "$fail2ban_settings" 'ignoreip = 100.64.0.0/10 fd7a:115c:a1e0::/48 192.0.2.7'
answer_script chosen-again fail2ban.sh '||||'
check chosen-again "then yes is the default" shows "Never ban your Tailscale devices?.*(Y/n): "
check chosen-again "the address question does not show the ranges" shows "never ban.* \[192\.0\.2\.7\]: "
answer_script range-typed fail2ban.sh '127.0.0.1/8 ::1 100.64.0.0/10|||' --no-fail2ban-never-ban-tailscale
run_script range-kept fail2ban.sh --defaults
check range-kept "the same three addresses stay when the user typed them" \
    has_settings "$fail2ban_settings" 'ignoreip = 127.0.0.1/8 ::1 100.64.0.0/10'
