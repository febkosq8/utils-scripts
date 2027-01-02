#!/bin/bash
# Test cases: the Proxmox container script, its questions. Run them with tests/run.sh --file proxmox-questions, or all of
# the area with tests/run.sh --step proxmox.
#
# See the section Tests in AGENTS.md for how to write a case, and tests/lib/checks.sh for an example. A block starts with a "#@ name" line
# that names the scripts it covers. It has a shell and a fake system of its own, so it uses nothing from another block.
# What is above the first block is loaded before each of them.

# These options answer every question about the container itself, so a run starts with the ones about the setup in it.
container_options="--id 100 --hostname a --system ubuntu-24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512
    --swap 0 --bridge vmbr0 --vlan 1 --mac-address 02:00:00:00:00:10 --ip dhcp --privileged --start-on-boot"

# Usage: join_answers ANSWER... Prints the answers the way answer_script wants them, with | between them.
join_answers() {
    local IFS='|'
    printf '%s' "$*"
}

# Usage: import_lines RUN. Prints what the run says and asks about the GitHub user to import, without the time of the log lines and
# the space behind an empty answer. The terminal shows a Ctrl-C as ^C.
import_lines() {
    grep -v DEBUG "$runs/$1/output" | sed 's/\^C$//' |
        grep -Eo "GitHub gave no .*|Found .*GitHub users?[ ,].*|Import from your .*|GitHub username.*|Use GitHub profile '[a-z-]*'" |
        sed 's/ $//'
}

# Usage: ends_soon COMMAND... COMMAND finds a process, and stops finding it. One that got a signal needs a moment to end, so this looks
# for up to 10 seconds.
ends_soon() {
    local tries_left=100
    while [ $tries_left -gt 0 ] && "$@" >/dev/null 2>&1; do
        tries_left=$((tries_left - 1))
        "$real_sleep" 0.1
    done
    not "$@" 2>/dev/null
}

# Succeeds when no process of a script under test is left.
no_process_left() {
    ends_soon env LC_ALL=C pgrep -f "$test_folder/"
}

folder_is_empty() {
    equals "" "$(ls -A "$1")"
}

#@ proxmox-container
# The \1 is a pause, so the status line is drawn while the question waits. In the file drawings, each \2 is one drawing on the last row.
reset_system
use_proxmox
test_case "ask: container, status line below the questions"
typed_answers=$(join_answers '' $'\1\e[B\e[A\1' $'we\1b' '' '' '' '' '' '' y '' 30 '' '' '' '' '' '' $'\1 \1 ' $'\x03')
answer_script waiting proxmox-container.sh "$typed_answers" $required_options --no-passwordless-sudo
drawing_mark=$(printf '\002')
status_line=" Stage 2 of 7: Questions ([0-9m ]*s) | Total [0-9m ]*s"
sed "s/${escape}7$escape\\[40;1H$escape\\[2K$status_line${escape}8/$drawing_mark/g" "$runs/waiting/output.raw" |
    tr -d '\r' > "$test_folder/drawings"
sed -n "/System of the container$/,/System of the container: /p" "$test_folder/drawings" > "$test_folder/list-drawings"
sed -n "/Public SSH keys that/,\$p" "$test_folder/drawings" > "$test_folder/checkbox-drawings"

check waiting "exit code 130" has_exit_code 130
check waiting "the status line is drawn while a plain question waits, in the middle of its answer" \
    grep -Eq "^${drawing_mark}*==> Host name .*: ${drawing_mark}*we${drawing_mark}+b" "$test_folder/drawings"
check waiting "the answer with a pause in it arrives whole" \
    state_file_has "Answer to \"Host name\": web (default: ubuntu-[a-z0-9]*)$"
check waiting "the status line is drawn while a list waits" file_has "$test_folder/list-drawings" "^$drawing_mark"
check waiting "the status line is drawn while a checkbox list waits" file_has "$test_folder/checkbox-drawings" "^$drawing_mark"
check waiting "the lists are drawn again after each key" \
    test "$(grep -c "$escape\[[0-9]*A" "$test_folder/drawings")" -ge 4
check waiting "a list never clears the screen below it" not shows "$escape\[J"
last_scroll_rows=$(tr '\033' '\n' < "$runs/waiting/output.raw" | grep -Eo "^\[([0-9]+;[0-9]+)?r" | tail -1)
check waiting "in the end the whole screen scrolls again" equals "[r" "$last_scroll_rows"
check waiting "the terminal has its old settings" shows "^TTY SAME"
check waiting "the state file says that Ctrl-C stopped it" state_file_has "You stopped this with Ctrl-C"

# No other guest has a VLAN here, and only one storage can hold the template.
check waiting "no VLAN is the default" file_has "$test_folder/drawings" "==> Use a VLAN for the container? (y/N): "
check waiting "after a yes, the VLAN tag cannot be empty" state_file_has "ERROR.*Give a VLAN tag from 1 to 4094\."
check waiting "the typed VLAN tag is used" state_file_has "INFO.*VLAN of the container: 30$"
check waiting "no MAC address of your own is the default" \
    file_has "$test_folder/drawings" "==> Set your own MAC address for the container? With no, Proxmox makes one (y/N): "
check waiting "the log says that Proxmox makes the MAC address" state_file_has "INFO.*MAC address of the container: Proxmox makes one$"
check waiting "the only storage for the template is used, with a line that says so" \
    state_file_has "INFO.*Storage to download the template to: local. There is no other choice\."
check waiting "that is no question" not shows "==> Storage to download the template to"

#@ proxmox-container
# One long run, with typed answers to all questions.
reset_system
use_proxmox
touch "$test_folder/flag.usb-storage"
printf "NAME SIZE\nusb:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst 1MB\n" > "$test_folder/flag.templates.usb"
echo "local:vztmpl/ubuntu-24.10-standard_24.10-0_amd64.tar.zst 1MB" > "$test_folder/flag.templates.local"
echo 'Port 2222' >> "$test_folder/root/etc/ssh/sshd_config"

# Three guests have a VLAN on the chosen bridge. The other cards must not show: another bridge, a snapshot and no VLAN.
guest_folder=$test_folder/root/etc/pve
mkdir -p "$guest_folder"/{lxc,qemu-server} "$test_folder/root/run/qemu-server"
cat > "$guest_folder/lxc/1010.conf" <<EOF
hostname: na$escape[31mme1
net0: name=eth0,bridge=vmbr1,ip=dhcp,tag=10
net1: name=eth1,bridge=vmbr0,tag=11
[snap]
net0: name=eth0,bridge=vmbr1,tag=12
EOF
cat > "$guest_folder/qemu-server/203.conf" <<'EOF'
ipconfig0: ip=192.0.2.60/24,gw=192.0.2.1
name: name2
net0: virtio=02:00:00:00:00:03,bridge=vmbr1,firewall=1,tag=50
EOF
cat > "$guest_folder/qemu-server/204.conf" <<'EOF'
agent: 1
name: name3
net0: virtio=02:00:00:00:00:0A,bridge=vmbr1,tag=50
EOF
cat > "$guest_folder/qemu-server/205.conf" <<'EOF'
name: plain
net0: virtio=02:00:00:00:00:05,bridge=vmbr1
EOF
# 1010 runs, 203 is off and is the one that changed last, and Proxmox does not name 204.
touch -t 202601010000 "$guest_folder"/*/*.conf
touch -t 202601020000 "$guest_folder/qemu-server/203.conf"
: > "$test_folder/root/run/qemu-server/204.pid"
fake lxc-info 'echo 4242'
fake nsenter 'echo "2: eth0    inet 192.0.2.11/24 brd 192.0.2.255 scope global eth0"'
fake qm '
    if [ "$1" = list ]; then
        echo "      VMID NAME                 STATUS     MEM(MB)    BOOTDISK(GB) PID"
        echo "       203 name2                stopped    2048              32.00 0"
        exit
    fi
    for card in "02:00:00:00:00:0b 192.0.2.99" "02:00:00:00:00:0a 192.0.2.61"; do
        printf "   {\n      \"hardware-address\" : \"%s\",\n      \"ip-addresses\" : [\n" "${card% *}"
        printf "         {\n            \"ip-address\" : \"%s\"\n         }\n      ]\n   },\n" "${card#* }"
    done'

typed_answers=(
    101 ''                          # Container ID: taken, then the default
    9 web 1 ''                      # System (there is no row 9), host name, storage for the disk, its size
    badinput 4 '' ''                # CPU cores: wrong, then right. Memory, swap
    $'\e[B'                         # Network bridge: the second one
    '' '$' n '$' y ''               # VLAN: yes, back from its table, no, back from the address, yes, the first row
    y '' 02-00-00-00-00-03 02-00-00-00-00-1a  # MAC address: yes, empty, the one of VM 203, then a free one
    192.168.1.9/24 192.168.1.9 ''   # Address. Gateway: the same address, then the default
    dawda '' ''                     # Privileged: wrong, then the default. Start on boot
    '' me                           # No GitHub profile, user
    $'\e[B \e[B\e[B\e[B\e[B\e[B\e[B \e[B\e[B \e[B '  # Scripts: no firewall, but git, docker and node
    '' ' ' "$test_folder/hostkey.pub"  # Sources of public keys: none is wrong, then a file and its path
    ' ' ' '                         # Its key: without a tick is wrong, then with one
    n ''                            # No sudo without a password, time zone
    $'\e[B\e[B \e[B \e[B '          # SSH settings: edit the port and the tries, block forwarding
    '' 11 5                         # SSH port: the one of this host. Login tries: wrong, then right
    $'\e[B\e[B ' ''                 # Fail2Ban settings: it may ban this host. Docker settings
    $'\e[B '                        # Node.js settings: no pnpm
    '' Alex '' a@b.c                # Git settings, name, email: empty is wrong, then right
    '' '' ''                        # Shell settings, update settings, create the container
)
answer_script all-typed proxmox-container.sh "$(join_answers "${typed_answers[@]}")"
screen=$runs/all-typed/output

test_case "ask: container, bad answers asked again"
check all-typed "exit code 0" has_exit_code 0
check all-typed "one error for the container ID that is taken" shows_times 1 "\[ERROR\].*'101' is already"
check all-typed "one error for the CPU cores" shows_times 1 "\[ERROR\].*cores: 'badinput'"
check all-typed "one error for the own address as the gateway" shows_times 1 "\[ERROR\].*gateway cannot be the address"
check all-typed "one error for an answer that is not yes or no" shows_times 1 "\[ERROR\].*y for yes.*not 'd'"
check all-typed "one error for no public SSH key" shows_times 1 "\[ERROR\].*needs an SSH key. Tick at least one row"
check all-typed "one error for the only key without its tick" shows_times 1 "\[ERROR\].*needs an SSH key. Tick at least one\.$"
check all-typed "one error for the login tries" shows_times 1 "\[ERROR\].*login tries: '11'"
check all-typed "one error for no email for Git" shows_times 1 "\[ERROR\].*needs an email"

test_case "ask: container, VLANs, storages, bridges and SSH port of this host"
check all-typed "yes is the default for a VLAN, and after going back to say no, no is the default" equals "(Y/n):
(Y/n): n
(y/N): y" "$(grep -o "==> Use a VLAN for the container? (.*$" "$screen" | cut -d ' ' -f 8- | sed 's/ $//')"
check all-typed "each guest on the bridge has a row, the one that changed last first, then by VLAN" equals \
"    VLAN          Used by           State    IP          Type
  > 50 (default)  VM 203 name2      Stopped  192.0.2.60  Static
    10            CT 1010 na31mme1  Running  192.0.2.11  DHCP
    50            VM 204 name3      Unknown  192.0.2.61  Unknown
    Other         <none>            <none>   <none>      <none>" \
    "$(grep -A5 "==> VLAN of the container$" "$screen" | sed -n 2,6p)"
check all-typed "the log has no VLAN after the no, and the picked one after the yes" equals "<none>
50" "$(sed -n 's/.*INFO.*VLAN of the container: //p' "$screen")"
check all-typed "the settings table has the SSH port of this host" shows "^  > \[keep\] SSH port  *2222  *The door"
check all-typed "the table of SSH ports starts on the one of this host, with 22 below it" equals \
"    Port            Used by
  > 2222 (default)  This machine ('proxmox')
    22              Standard port
    Other           <none>" "$(grep -A4 "==> SSH port of the container$" "$screen" | sed -n 2,5p)"
grep -A1 "^    Storage  *Type  *Free / Total$" "$screen" > "$test_folder/storage-table"
check all-typed "the table of storages has the type" file_has "$test_folder/storage-table" "^    local  *dir  *<none>$"
grep -A1 "^    Bridge  *Address  *Used by$" "$screen" > "$test_folder/bridge-table"
check all-typed "the table of bridges has the number of guests" \
    file_has "$test_folder/bridge-table" "^  > vmbr0 (default)  *<none>  *1 guest$"
check all-typed "the table of bridges has the address" shows "^    vmbr1  *192.0.2.5/24  *4 guests$"
check all-typed "the sources of public SSH keys are a table" shows "Source  *What it adds$"

test_case "ask: container, own MAC address"
check all-typed "after a yes, it cannot be empty" shows_times 1 "\[ERROR\].*Give a MAC address, such as 02:00:00:00:00:10\."
check all-typed "one that a VM has is refused, with the name of that VM" \
    shows_times 1 "\[ERROR\].*MAC address '02:00:00:00:00:03' is already used by VM '203' ('name2')\."
check all-typed "the log has the typed one in the form of Proxmox" shows "INFO.*MAC address of the container: 02:00:00:00:00:1A$"
check all-typed "the summary has it" shows "^  MAC address  *02:00:00:00:00:1A$"
check all-typed "a line in the note says how to give the next container one" \
    file_has "$runs/all-typed/note" "^This container has a MAC address of your choice\. Add <code>--mac-address</code> with another one"

test_case "ask: container, one settings table per script"
check all-typed "one list of the scripts, then a table for each ticked one with settings, and typed values right after their table" equals \
"Scripts to run
SSH settings (1 of 7)
SSH port
Login tries per
Fail2Ban settings (2 of 7)
Docker settings (3 of 7)
Node.js settings (4 of 7)
Git settings (5 of 7)
Shell settings (6 of 7)
Automatic update settings (7 of 7)" "$(sed "s/$escape\[?25[hl]//g" "$screen" |
    grep -Eo "^==> (Scripts to run|[A-Z][A-Za-z0-9. ]* settings \([0-9] of [0-9]\)|SSH port|Login tries per)" | cut -c5- | uniq)"
check all-typed "the header of the list of scripts" shows "^ *Script  *What it does$"
check all-typed "the header of a settings table" shows "^ *Setting  *Now  *What it does$"
check all-typed "a value that is used says keep" shows "^    \[keep\] Login tries  *3  *Wrong tries"
check all-typed "a value that is asked says edit" shows "^  > \[edit\] Login tries  *3  *Wrong tries"
check all-typed "a setting that is on says on" shows "^  > \[on\]   Restart if needed  *On  *If an update needs it"
check all-typed "a value that is not set says none" shows "^    \[keep\] At a set time  *<none>  "
check all-typed "no row has the name of an option" not shows "^ *>\{0,1\} *\[[a-z ]*\] .*--"

test_case "ask: container, table of systems"
grep -A8 "System of the container$" "$screen" > "$test_folder/system-table"
check all-typed "each system has its newest version first, and an older build does not count as downloaded" equals \
"    System                  LTS     Template
    ubuntu-24.10            No      Needs download
  > ubuntu-24.04 (default)  Yes     Downloaded on 'usb'
    debian-13               <none>  Needs download
    fedora-44               <none>  Needs download
    fedora-43               <none>  Needs download
    rockylinux-10           <none>  Needs download
    archlinux               <none>  Needs download" "$(sed -n 2,9p "$test_folder/system-table")"
check all-typed "the table is in the state file" state_file_has "^ubuntu-24.04   Yes     Downloaded on 'usb'$"
check all-typed "the choice is in the log" shows "System of the container: ubuntu-24.04$"
check all-typed "a line says that the template is there already" shows "INFO.*The template is already downloaded on 'usb'\.$"
check all-typed "no question about a storage for the template" not shows "Storage to download the template to"
check all-typed "nothing is downloaded" not called_like "pveam download"

test_case "ask: container, numbers and ticks used"
check all-typed "the container has the typed host name, template and cores" \
    called_like "pct create 100 usb:vztmpl/ubuntu-24.04.*--hostname web .*--cores 4 .*--rootfs local:15 "
check all-typed "the container has the chosen network" \
    called_like "--net0 name=eth0,bridge=vmbr1,ip=192.168.1.9/24,gw=192.168.1.1,tag=50,hwaddr=02:00:00:00:00:1A --unprivileged 1"
check all-typed "only the ticked steps run, in order" equals \
"base-system.sh create-user.sh latest-git.sh git.sh harden-ssh.sh fail2ban.sh shell-profile.sh docker.sh node.sh login-messages.sh \
quiet-messages.sh auto-updates.sh" "$(grep -Eo "download/[a-z0-9-]+\.sh" "$runs/all-typed/calls" | sed 's#.*/##' | paste -sd ' ' -)"
check all-typed "node.sh gets no option for pnpm" called_like "node.sh --defaults$"
check all-typed "harden-ssh.sh gets the SSH port" called_like "harden-ssh.sh --defaults --ssh-port 2222 "
check all-typed "harden-ssh.sh gets the blocked forwarding" called_like "harden-ssh.sh .* --ssh-block-forwarding$"
check all-typed "git.sh gets the name" called_like "git.sh --defaults --git-name Alex"
check all-typed "no password is asked for during the setup" not called_like "-- passwd"
check all-typed "the password for me is left for the to-do list" shows "Ask you for a new password for 'me'\."

test_case "note: every answer is in the command, and the time is the state file's"
check all-typed "the command has exactly the options of the answers, without the fixed address, gateway and MAC address" equals \
"<--defaults> <--user> <me> <--hostname> <web> <--system> <ubuntu-24.04> <--template-storage> <usb> <--storage> <local> <--disk> <15> \
<--cores> <4> <--memory> <2048> <--swap> <1024> <--bridge> <vmbr1> <--vlan> <50> <--start-on-boot> \
<--add-file-public-ssh-keys> <$test_folder/hostkey.pub> <--no-passwordless-sudo> <--timezone> <Europe/London> <--ssh-port> <2222> \
<--ssh-max-login-tries> <5> <--ssh-block-forwarding> <--skip> <firewall> <--no-fail2ban-never-ban-host> <--docker> \
<--docker-without-sudo> <--node> <--no-pnpm> <--zsh> <--git> <--git-name> <Alex> <--git-email> <a@b.c> <--no-git-use-github-ssh>" \
    "$(note_options all-typed | paste -sd ' ' -)"
# The questions take a while, so a time taken after them would not match the name of the state file.
made_time=$(sed -n 's/^<div>Made \(.*\) by .*/\1/p' "$runs/all-typed/note")
check all-typed "the time in the note is a full UTC time" grep -Eqx "$time_pattern" <<< "$made_time"
check all-typed "there is a state file with that time" test -f "$state_folder/$(tr ' :' '_-' <<< "$made_time")-proxmox-container.log"

test_case "ask: container, Fail2Ban can ban this host"
check all-typed "the row of this host has its address on the bridge" shows "\[on\]   Never ban this host  192.0.2.5  *Proxmox can"
check all-typed "fail2ban.sh gets no address when it is switched off" called_like "fail2ban.sh --defaults$"
check all-typed "no line says that this host is never banned" not shows "Never banned\|Fail2Ban never bans"
# The host has two addresses here. Its row is switched off with a key and, on a simple terminal, with its number.
fake ip '
    case "$*" in
        "-br -4 addr show dev vmbr0") echo "vmbr0 UP 192.0.2.10/24 192.0.2.140/28 " ;;
        *) exec "$STORE/bin/ip" "$@" ;;
    esac'
ask_fail2ban='
    skip=" harden-ssh firewall shell-profile auto-updates" tailscale=0 docker=0 node=0 git=0
    bridge=vmbr0 ban_after= ban_time= never_ban= never_ban_host_on=1 never_ban_tailscale=
    never_ban_host=$(host_addresses | paste -sd " " -)
    ask_settings
    echo "never banned: <$never_ban_host>, on: $never_ban_host_on, Tailscale: <$never_ban_tailscale>"'
answer_function with-keys proxmox-container.sh $'\e[B\e[B ' "$ask_fail2ban"
TERM=dumb answer_function with-numbers proxmox-container.sh 'all|3|' "$ask_fail2ban"
for run_name in with-keys with-numbers; do
    check $run_name "$run_name: exit code 0" has_exit_code 0
    check $run_name "$run_name: the row starts on, with both addresses" \
        shows "\[on\]   Never ban this host  192.0.2.10, 192.0.2.140  Proxmox can"
    check $run_name "$run_name: the row can be switched off" shows "\[off\]  Never ban this host  Off  *Proxmox can"
    check $run_name "$run_name: the row for other addresses is empty" shows "\[keep\] Never ban others  *<none>"
    check $run_name "$run_name: no address is left" shows "never banned: <>, on: 0, Tailscale: <>$"
    check $run_name "$run_name: without Tailscale there is no row for it" not shows "Never ban Tailscale"
done
# The Tailscale settings have a table of their own, before this one.
with_tailscale="tailscale=1 routes= exit_node= accept_routes= interfaces= forward=
    ${ask_fail2ban/tailscale=0/}"
TERM=dumb answer_function tailscale-row proxmox-container.sh '4||' "$with_tailscale"
check tailscale-row "the row for Tailscale devices starts off" shows "\[off\]  Never ban Tailscale  *Off  *No lockout"
check tailscale-row "it can be switched on" shows "on: 1, Tailscale: <1>$"
check with-numbers "a simple terminal takes no all for settings" \
    shows "ERROR.*Enter numbers from 1 to '4', separated by spaces, not 'all'"

#@ proxmox-container git
# One run with --defaults and fixed values. Another container on the network has a gateway, and root has a key that GitHub knows.
reset_system
use_proxmox
rm -f "$test_folder"/second-key*
ssh-keygen -q -t ed25519 -N '' -C x -f "$test_folder/second-key"
cat "$test_folder/hostkey.pub" "$test_folder/second-key.pub" > "$test_folder/web"
cat "$test_folder/second-key.pub" > "$test_folder/github"
mkdir -p "$test_folder/root/etc/pve/lxc" "$test_folder/root/home/root/.ssh"
echo "net0: name=eth0,bridge=vmbr0,ip=192.168.1.51/24,gw=192.168.1.2,tag=20" > "$test_folder/root/etc/pve/lxc/101.conf"
cp "$test_folder/hostkey" "$test_folder/root/home/root/.ssh/github"
fake ssh 'echo "ssh $*" >> "$TEST_FOLDER/calls"'
key_address="https://keys.example/key?page=1&name='2'"
run_script fixed proxmox-container.sh --defaults $required_options --github-user some-name --add-github-user-public-ssh-keys \
    --add-url-public-ssh-keys "$key_address" --ip 192.168.1.50 --gateway 192.168.2.1 --vlan 20 --id 120 --privileged --docker \
    --no-start-on-boot
note_options fixed > "$test_folder/options"

test_case "container fixed address"
check fixed "exit code 0" has_exit_code 0
check fixed "container 120 gets the given address with /24, the gateway and the VLAN" \
    called_like "pct create 120 .*ip=192.168.1.50/24,gw=192.168.2.1,tag=20 "
check fixed "a gateway outside the network only gets a warning" \
    shows_times 1 "WARN.*Gateway '192.168.2.1' may not work for '192.168.1.50/24': "
check fixed "one line says that a plain address gets /24" \
    shows_times 1 "INFO.*No '/bits' given, so this uses '192.168.1.50/24'\.$"
check fixed "--gateway wins, so no line is about the gateway of another container" not shows "uses it too"
check fixed "it is privileged, and not started on boot" called_like "--unprivileged 0 --features nesting=1 --onboot 0"
check fixed "the command in the note has the VLAN" file_has "$test_folder/options" "^<--vlan>$"
check fixed "the command in the note leaves out the address and the gateway" \
    not file_has "$test_folder/options" "^<--ip>$\|^<--gateway>$"
check fixed "a line in the note says so" file_has "$runs/fixed/note" "^This container has a fixed address\. "

test_case "container address keys: passed on, once each, quoted in the note"
check fixed "the container gets 2 keys, with no repeats" equals 2 "$(grep -c "" "$test_folder/container-keys")"
check fixed "the address is read once" equals 1 "$(grep -cxF "$key_address" "$runs/fixed/calls")"
check fixed "create-user.sh copies the keys of root" \
    called_like "create-user.sh --defaults --user me --add-user-public-ssh-keys root --passwordless-sudo$"
check fixed "the command in the note has the address" \
    equals "<$key_address>" "$(grep -A1 -xF -e "<--add-url-public-ssh-keys>" "$test_folder/options" | tail -1)"
github_link='<a href="https://github.com/some-name.keys">github.com/some-name</a> (1)'
address_link="<a href=\"https://keys.example/key?page=1&amp;name=&#39;2&#39;\">https://keys.example/key?page=1&amp;name='2'</a> ("
note_rows fixed > "$test_folder/rows"
check fixed "the details in the note have both sources as links, with the quotes in the address escaped" \
    grep -qF "$github_link, $address_link" "$test_folder/rows"

test_case "container: with --defaults, GitHub is not asked about the SSH keys on this host"
check fixed "ssh is not called" not called_like "^ssh "

#@ proxmox-container
# One full run shows that a bad address stops the script. The others only need the functions that look at an address. That a plain
# address gets /24 is also in "container fixed address", as an option, and in "ask: container, default gateway", as an answer.
reset_system
use_proxmox
test_case "container plain address gets /24"
run_script bad-option proxmox-container.sh --defaults $required_options --ip 192.0.2.6/33 --gateway 192.0.2.1
check bad-option "exit code 1 for a bad address" has_exit_code 1
check bad-option "the error names the address" shows "ERROR.*Not a valid address: '192.0.2.6/33'"
check bad-option "no container is made" not called_like "pct create"
run_function addresses proxmox-container.sh '
    gateway=
    for address in 192.0.2.6 192.0.2.6/28 192.0.2.6/ 192.0.2.256; do
        find_problem check_ip "$address"
        ip_with_bits "$address"
        echo "$address: ${problem:-$answer}"
    done
    ip=192.0.2.6/24
    echo "own address: $(check_gateway 192.0.2.6)"'
check addresses "a plain address gets /24" shows "^192.0.2.6: 192.0.2.6/24$"
check addresses "given bits stay" shows "^192.0.2.6/28: 192.0.2.6/28$"
check addresses "only the plain addresses get a line that says so" shows_times 2 "INFO.*No '/bits' given, so this uses"
check addresses "a slash without bits is refused" shows "^192.0.2.6/: Not a valid address: '192.0.2.6/'"
check addresses "a number over 255 is refused" shows "^192.0.2.256: Not a valid address: '192.0.2.256'"
check addresses "the own address is refused as the gateway" shows "^own address: The gateway cannot be the address"

#@ proxmox-container
# Usage: guest_config ID ADDRESS [VLAN]. A container on the bridge. ADDRESS is as in the config of Proxmox, such as dhcp. The part
# behind [snapshot] is from an older state, so it must not count.
guest_config() {
    {
        echo "net0: name=eth0,bridge=vmbr0,ip=$2${3:+,tag=$3},type=veth"
        echo "[snapshot]"
        echo "net0: name=eth0,bridge=vmbr0,ip=192.0.2.60/24,gw=192.0.2.4,tag=30"
    } > "$test_folder/root/etc/pve/lxc/$1.conf"
}

reset_system
use_proxmox
mkdir -p "$test_folder/root/etc/pve/lxc"
guest_config 101 192.0.2.50/24,gw=192.0.2.1
guest_config 102 192.0.2.51/24,gw=192.0.2.2
guest_config 103 192.0.2.52/24,gw=192.0.2.2
guest_config 104 192.0.2.53/24,gw=192.0.2.3 20
guest_config 105 192.0.2.54/24,gw=192.0.2.3 40
guest_config 106 dhcp 40
guest_config 107 dhcp 40
guest_config 108 dhcp 30
guest_config 109 dhcp 50
# With DHCP, every container that runs got the gateway .5. Only 108 is off.
fake lxc-info 'echo "lookup $2" >> "$TEST_FOLDER/calls"; [ "$2" != 108 ] && echo "$2"'
fake nsenter '
    case "$*" in
        "-t $2 -n ip -o -4 addr show dev eth0 scope global")
            echo "2: eth0    inet 192.0.2.$2/24 brd 192.0.2.255 scope global dynamic eth0" ;;
        "-t $2 -n ip -4 route show default dev eth0")
            echo "default via 192.0.2.5 proto dhcp src 192.0.2.$2 metric 100" ;;
        *) exit 1 ;;
    esac'
# The host uses .9, over a VLAN interface on the bridge.
fake ip '
    case "$*" in
        "route show default") echo "default via 192.0.2.9 dev lan5 proto static" ;;
        "-o link show dev lan5") echo "7: lan5@vmbr0: <UP> mtu 1500" ;;
        *) exec "$STORE/bin/ip" "$@" ;;
    esac'

# That --gateway wins is in "container fixed address".
test_case "container gateway, no questions"
run_script default-gateway proxmox-container.sh --defaults $required_options --ip 192.0.2.6/24 --vlan 40
check default-gateway "exit code 0" has_exit_code 0
check default-gateway "the container gets the gateway that most containers on VLAN 40 use" \
    called_like "pct create .*ip=192.0.2.6/24,gw=192.0.2.5[, ]"
check default-gateway "one line says where it is from" shows_times 1 "INFO.*Container '106' uses.*'192.0.2.5'.*uses it too\.$"
check default-gateway "the screen does not tell why" not shows DEBUG
check default-gateway "the state file has the network" state_file_has "network of '192.0.2.6/24' is '192.0.2.0' to '192.0.2.255'"
check default-gateway "the state file has why 101 does not count" \
    state_file_has "'101', card 'eth0': bridge 'vmbr0', VLAN <none>. Does not count: other VLAN"
check default-gateway "the state file has what the lookup of 106 found" \
    state_file_has "'106', looked up: address '192.0.2.106', gateway '192.0.2.5' now"
check default-gateway "the state file has how many use the gateway" state_file_has "use gateway '192.0.2.5': '2'"
check default-gateway "the state file has the choice" state_file_has "Chosen as the default gateway: '192.0.2.5'"

run_script no-gateway proxmox-container.sh --defaults $required_options --ip 192.0.2.38/28 --vlan 30
check no-gateway "exit code 1 when there is only a guess" has_exit_code 1
check no-gateway "the error names the option and the guess" \
    shows "ERROR.*needs a gateway.*--gateway <gatewayAddress>.*it may be '192.0.2.33', but that is a guess"
check no-gateway "no container is made" not called_like "pct create"

# Each network in a shell of its own, as ask_gateway ends the script when there is only a guess.
run_function networks proxmox-container.sh '
    verbose=1 bridge=vmbr0 back=
    for network in "192.0.2.6/24" "192.0.2.6/24 20" "192.0.2.6/24 30" "192.168.1.9/22 30" "192.0.2.9/24 30" "192.0.2.33/28 30" \
        "192.0.2.6/32 30"; do
        ip=${network% *} vlan=${network#"$ip"}
        vlan=${vlan# }
        (ask_gateway; echo "$network: $answer") 2>&1 | sed "s#.*\[ERROR\]#$network:#"
    done'
check networks "without a VLAN, it is the one that two of the three containers use" shows "^192.0.2.6/24: 192.0.2.2$"
check networks "the line about it names the first container that has it" shows "INFO.*Container '102' uses.*uses it too\.$"
check networks "on VLAN 20, it is the one of the only container there" shows "^192.0.2.6/24 20: 192.0.2.3$"
check networks "the line about it names that container" shows "INFO.*Container '104' uses.*uses it too\.$"
check networks "on VLAN 30, where 108 is off, it is the one of the host" shows "^192.0.2.6/24 30: 192.0.2.9$"
check networks "the line about it names the host" shows "INFO.*The gateway of host 'proxmox' is.*uses it too\.$"
check networks "a debug line says that 108 is off" shows "'108', looked up: it is not running\. Does not count"
check networks "in a /22, the guess is the first address of the network" \
    shows "^192.168.1.9/22 30:.*needs a gateway.*it may be '192.168.0.1', but that is a guess"
check networks "the own address is not the gateway, so the first address is a guess" \
    shows "^192.0.2.9/24 30:.*needs a gateway.*it may be '192.0.2.1', but that is a guess"
check networks "no guess when the first address is that of the container" shows "^192.0.2.33/28 30:.*needs a gateway.*Address>\.*[^']*$"
check networks "no guess in a network of one address" shows "^192.0.2.6/32 30:.*needs a gateway.*Address>\.*[^']*$"

# The own address is refused as the gateway. The answer .7 is the default while the address stays, and a new address brings a new default.
test_case "ask: container, default gateway"
answer_script going-back proxmox-container.sh '192.0.2.6|192.0.2.6|192.0.2.7|$|$|192.0.2.38/28|||||n' $required_options --id 100 \
    --hostname a --system ubuntu-24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 \
    --bridge vmbr0 --vlan 30 --mac-address 02:00:00:00:00:10 --privileged --start-on-boot --passwordless-sudo \
    --timezone Europe/London --skip harden-ssh --skip shell-profile --skip firewall --skip fail2ban --skip auto-updates
check going-back "exit code 1 after the answer no" has_exit_code 1
defaults_shown=$(grep -o "Gateway address \[[0-9.]*\]\|The gateway of host\|the first address is the default" \
    "$runs/going-back/output")
check going-back "a line says where a default is from, a typed gateway is the default after going back, and a new address changes it" \
    equals "The gateway of host
Gateway address [192.0.2.9]
Gateway address [192.0.2.9]
Gateway address [192.0.2.7]
the first address is the default
Gateway address [192.0.2.33]" "$defaults_shown"
check going-back "a line says that the first address is a guess, and why" shows_times 1 \
    "Could not read .* gateway from the containers on this network, so the first address is the default\. This is a guess"
check going-back "the own address is refused as the gateway" shows_times 1 "ERROR.*gateway cannot be the address"
check going-back "a plain address gets /24, with one line that says so" \
    shows_times 1 "INFO.*No '/bits' given, so this uses '192.0.2.6/24'\.$"
check going-back "after going back, the address is the default with its bits" shows "or dhcp \[192.0.2.6/24\]: "
check going-back "Enter takes the default" shows "192.0.2.38/28, gateway 192.0.2.33$"
check going-back "the containers are looked up once" equals 1 "$(grep -c "^lookup" "$runs/going-back/calls")"

#@ proxmox-container git
# The SSH keys come first, then the Git settings of root, then those of the login users me and ubuntu.
reset_system
use_proxmox
root_home=$test_folder/root/home/root
mkdir -p "$root_home/.ssh"
printf '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$test_folder/flag.profile"
fake ssh 'echo "ssh $*" >> "$TEST_FOLDER/calls"; cat "$TEST_FOLDER/reply" >&2; exit 1'
no_shell="You've successfully authenticated, but GitHub does not provide shell access."
ask_for_profile='
    verbose=1
    find_github_user
    github_found_show
    ask_github_profile "$github_found" "$github_rows"
    echo "chosen: ${github_user:-<none>}"'

test_case "ask: container, GitHub user found on the host"
echo "Hi octocat! $no_shell" > "$test_folder/reply"
answer_function nothing-found proxmox-container.sh '' "$ask_for_profile"
check nothing-found "nothing found: exit code 0" has_exit_code 0
check nothing-found "with nothing found, no is the default" \
    equals "Import from your GitHub profile? (y/N):" "$(import_lines nothing-found)"
check nothing-found "Enter then imports nothing" shows "^chosen: <none>$"
check nothing-found "without a key, GitHub is not asked" not called_like "^ssh "
check nothing-found "a debug line says that there is no key" shows "DEBUG.*There is no private SSH key on this machine ('proxmox')"
for login_name in root me ubuntu; do
    check nothing-found "a debug line says that the Git settings of $login_name have no name" \
        shows "DEBUG.*Git settings of user '$login_name': found <none>"
done

HOME=$test_folder/root/home/me git config --global github.user other-cat
HOME=$test_folder/root/home/ubuntu git config --global github.user third-cat
answer_function login-user proxmox-container.sh n "$ask_for_profile"
check login-user "Git settings of login users: exit code 0" has_exit_code 0
check login-user "without a key and a name for root, the first login user with a name in the Git settings gives the default" \
    equals "Found GitHub user 'other-cat' in the Git settings of user 'me' on this machine ('proxmox').
Import from your GitHub profile? (Y/n): n" "$(import_lines login-user)"
check login-user "the Git settings of a login user are read as that user" called_like "^runuser -u me -- env .* git config "

cp "$test_folder/hostkey" "$root_home/.ssh/github"
HOME=$root_home git config --global user.email 1+octocat@users.noreply.github.com
echo "Hi some-name/repo! $no_shell" > "$test_folder/reply"
answer_function deploy-key proxmox-container.sh '||' "$ask_for_profile"
check deploy-key "a deploy key: exit code 0" has_exit_code 0
check deploy-key "a deploy key does not count, so the user in the Git settings of root is the default" \
    equals "GitHub gave no user name for the private SSH keys on this machine ('proxmox'): '1' a deploy key of a repository.
Found GitHub user 'octocat' in the Git settings of user 'root' on this machine ('proxmox').
Import from your GitHub profile? (Y/n):
GitHub username [octocat]:
Use GitHub profile 'octocat'" "$(import_lines deploy-key)"
check deploy-key "Enter imports that user" shows "^chosen: octocat$"
check deploy-key "a debug line says that it is a deploy key" shows "DEBUG.*github': a deploy key"

# After a no, no is the default when going back, and a refused name is not offered again.
HOME=$root_home git config --global github.user other-cat
echo "Hi octocat! $no_shell" > "$test_folder/reply"
answer_script going-back proxmox-container.sh $'n|$|y||n|\x03' $container_options
found_line="Found GitHub user 'octocat', as GitHub knows an SSH key on this machine ('proxmox'): '$root_home/.ssh/github'."
check going-back "exit code 130 after Ctrl-C at the username" has_exit_code 130
check going-back "the SSH key wins over the Git settings, no is the default after a no, and a refused name is not offered again" \
    equals "$found_line
Import from your GitHub profile? (Y/n): n
$found_line
Import from your GitHub profile? (y/N): y
GitHub username [octocat]:
Use GitHub profile 'octocat'
GitHub username:" "$(import_lines going-back)"
check going-back "GitHub is asked once" equals 1 "$(grep -c "^ssh .*BatchMode=yes .*git@github.com$" "$runs/going-back/calls")"
check going-back "the state file has the command" state_file_has "DEBUG.*Reads with: timeout 10 ssh "

#@ proxmox-container git
# Several keys, of root and the login users me and ubuntu. The fake GitHub answers with the file reply.NAME for the key NAME, or not at
# all.
reset_system
use_proxmox
root_ssh_folder=$test_folder/root/home/root/.ssh
me_ssh_folder=$test_folder/root/home/me/.ssh
ubuntu_ssh_folder=$test_folder/root/home/ubuntu/.ssh
mkdir -p "$root_ssh_folder"
rm -f "$test_folder"/reply.* "$test_folder"/locked-key*
for login_name in octocat other-cat; do
    printf '{"login":"%s","id":1,"name":"Cat","email":"o@b.c"}' "$login_name" > "$test_folder/flag.profile.$login_name"
done
no_shell="You've successfully authenticated, but GitHub does not provide shell access."
fake ssh '
    echo "ssh $*" >> "$TEST_FOLDER/calls"
    while [ "$1" != -i ]; do shift; done
    cat "$TEST_FOLDER/reply.${2##*/}" >&2
    exit 255'
ask_for_profile='
    verbose=1
    ask_all() {
        if [ -z "${github_found+set}" ]; then
            find_github_user
            github_found_show
        fi
        ask_github_profile "$github_found" "$github_rows"
    }
    back_run ask_all "github_user profile_name profile_email github_email"
    echo "chosen: ${github_user:-<none>}"'

test_case "ask: container, each SSH key on this host"
ssh-keygen -q -t ed25519 -N secret -f "$test_folder/locked-key"
cp "$test_folder/locked-key" "$root_ssh_folder/locked"
answer_function only-locked proxmox-container.sh '' "$ask_for_profile"
check only-locked "only a key with a passphrase: exit code 0" has_exit_code 0
check only-locked "with only a key with a passphrase, one line says why there is no name" \
    equals "GitHub gave no user name for the private SSH keys on this machine ('proxmox'): '1' not asked because of its passphrase.
Import from your GitHub profile? (y/N):" "$(import_lines only-locked)"
check only-locked "GitHub is then not asked at all" not called_like "^ssh "

cp "$test_folder/hostkey" "$root_ssh_folder/refused"
cp "$test_folder/hostkey.pub" "$root_ssh_folder/refused.pub"
echo "git@github.com: Permission denied (publickey)." > "$test_folder/reply.refused"
echo x > "$root_ssh_folder/known_hosts"
ln -s "$test_folder/hostkey" "$root_ssh_folder/link"
answer_function no-account proxmox-container.sh '' "$ask_for_profile"
check no-account "no account: exit code 0" has_exit_code 0
check no-account "without an account, one line says why, and no is the default" \
    equals "GitHub gave no user name for the private SSH keys on this machine ('proxmox'): '1' not asked because of its passphrase, \
'1' not known to GitHub.
Import from your GitHub profile? (y/N):" "$(import_lines no-account)"
check no-account "GitHub is not asked about a link, a key with a passphrase or another file" \
    equals 1 "$(grep -c "^ssh " "$runs/no-account/calls")"
check no-account "a debug line about the key with a passphrase" \
    shows "SSH key '$root_ssh_folder/locked': not asked because of its passphrase\."
check no-account "a debug line about the key that GitHub does not know" \
    shows "SSH key '$root_ssh_folder/refused': not known to GitHub\."

# GitHub knows only the key of a login user. The copy step then lists the keys that GitHub was asked about, and the one with a passphrase.
cp "$test_folder/hostkey" "$me_ssh_folder/id_me"
echo "Hi octocat! $no_shell" > "$test_folder/reply.id_me"
PTY_COLUMNS=400 answer_function login-user proxmox-container.sh 'y|' '
    find_github_user
    github_found_show
    ask_private_keys me'
check login-user "a key of a login user: exit code 0" has_exit_code 0
check login-user "a key of a login user gives the default, also when GitHub does not know the key of root" \
    equals "Found GitHub user 'octocat', as GitHub knows an SSH key on this machine ('proxmox'): '$me_ssh_folder/id_me'." \
    "$(import_lines login-user)"
asked_keys=$(sed -n 's/^ssh -F none -i \(.*\) -o IdentitiesOnly=yes .*/\1/p' "$runs/login-user/calls" | sort)
grep -E "\[ \] key[0-9]" "$runs/login-user/output" > "$test_folder/copy-table"
listed_keys=$(grep -v "has a passphrase" "$test_folder/copy-table" | grep -o "$test_folder/[^ ]*" | sort)
check login-user "GitHub is asked about the keys that the copy step lists, except those with a passphrase" \
    equals "$listed_keys" "$asked_keys"
check login-user "these are the key of root and the one of the login user" equals 2 "$(grep -c . <<< "$asked_keys")"
check login-user "the copy step also lists the key with a passphrase" file_has "$test_folder/copy-table" "/locked (.*has a passphrase)"
check login-user "the keys are looked up once for both" shows_times 1 "INFO.*Looking for private SSH keys of the users"

for key_name in a "work key"; do
    cp "$test_folder/hostkey" "$root_ssh_folder/$key_name"
    echo "Hi octocat! $no_shell" > "$test_folder/reply.$key_name"
done
answer_function one-account proxmox-container.sh '||' "$ask_for_profile"
check one-account "one account: exit code 0" has_exit_code 0
check one-account "one account is the default, with all its key files, also those of two users" \
    equals "Found GitHub user 'octocat', as GitHub knows an SSH key on this machine ('proxmox'): '$root_ssh_folder/a', \
'$root_ssh_folder/work key', '$me_ssh_folder/id_me'.
Import from your GitHub profile? (Y/n):
GitHub username [octocat]:
Use GitHub profile 'octocat'" "$(import_lines one-account)"

# Another user has a key of another account. The answers are the second row, back, and then Other.
cp "$test_folder/hostkey" "$ubuntu_ssh_folder/b"
echo "Hi other-cat! $no_shell" > "$test_folder/reply.b"
PTY_COLUMNS=400 answer_function two-accounts proxmox-container.sh $'|\e[B|$|\e[B|octocat|' "$ask_for_profile"
check two-accounts "several accounts: exit code 0" has_exit_code 0
check two-accounts "several accounts are in a table, and going back to it works" \
    equals "Found '2' GitHub users, as GitHub knows several SSH keys on this machine ('proxmox').
Import from your GitHub profile? (Y/n):
Use GitHub profile 'other-cat'
GitHub username: octocat
Use GitHub profile 'octocat'" "$(import_lines two-accounts)"
check two-accounts "the header of the table" shows "GitHub user  *SSH key file$"
check two-accounts "the first account has a row with all its keys, and is the default" \
    shows "octocat (default)  *$root_ssh_folder/a, $root_ssh_folder/work key, $me_ssh_folder/id_me$"
check two-accounts "the second account has a row" shows "other-cat  *$ubuntu_ssh_folder/b$"
check two-accounts "the last row is Other" shows "Other  *<none>$"
check two-accounts "the name typed after Other is used" shows "^chosen: octocat$"
check two-accounts "GitHub is asked once for each key" \
    equals 5 "$(grep -c "^ssh -F none -i $test_folder/root/home/.* -o IdentitiesOnly=yes " "$runs/two-accounts/calls")"
check two-accounts "a debug line about a key with a space in its name" \
    shows "SSH key '$root_ssh_folder/work key': GitHub user 'octocat'\."

# Each ssh writes down how many run at that moment.
mkdir "$test_folder/running"
fake ssh '
    : > "$TEST_FOLDER/running/$$"
    '"$real_sleep"' 0.2
    ls "$TEST_FOLDER/running" | wc -l >> "$TEST_FOLDER/running-counts"
    rm "$TEST_FOLDER/running/$$"
    echo "Hi octocat! You are in." >&2
    exit 1'
run_function many-keys proxmox-container.sh 'github_keys_ask "$(printf "/keys/%s\n" 1 2 3 4 5 6 7 8 9 10 11 12)"'
check many-keys "12 keys: exit code 0" has_exit_code 0
check many-keys "each of the 12 keys gets its answer" shows_times 12 "^/keys/[0-9]*.octocat.GitHub user 'octocat'$"
check many-keys "never more than 10 are asked at the same time" \
    test "$(sort -n "$test_folder/running-counts" | tail -1)" -le 10

# Ctrl-C while GitHub does not answer. The ssh for the key a sends it, once all five run.
rm -rf "$test_folder/temporary"
mkdir "$test_folder/temporary"
: > "$test_folder/ssh-processes"
fake ssh '
    echo $$ >> "$TEST_FOLDER/ssh-processes"
    case $* in
        *"/.ssh/a -o"*)
            while [ "$(wc -l < "$TEST_FOLDER/ssh-processes")" -lt 5 ]; do '"$real_sleep"' 0.1; done
            trap "" INT
            kill -INT 0 ;;
    esac
    exec '"$real_sleep"' 30'
TMPDIR=$test_folder/temporary answer_script no-answer proxmox-container.sh '' $container_options
check no-answer "exit code 130 after Ctrl-C while GitHub does not answer" has_exit_code 130
check no-answer "five ssh processes were running" equals 5 "$(grep -c . "$test_folder/ssh-processes")"
while read -r process_id; do
    check no-answer "ssh process $process_id does not run any more" ends_soon kill -0 "$process_id"
done < "$test_folder/ssh-processes"
check no-answer "no temporary file is left" folder_is_empty "$test_folder/temporary"

#@ proxmox-container
# The spinner sleeps 0.1 seconds between two drawings, and shows from the fourth one on. Here each of these takes longer and writes a line
# to naps. The check of container ID 102 waits for five of them, so the spinner has turned by then on any computer. With flag.ctrl-c, it
# then sends the signal of a Ctrl-C to all processes of the terminal.
reset_system
use_proxmox
fake sleep '
    [ "$1" = 0.1 ] || exec '"$real_sleep"' "$@"
    echo nap >> "$TEST_FOLDER/naps"
    exec '"$real_sleep"' 0.5'
fake pvesh '
    case "$*" in
        *"--vmid 102"*)
            : > "$TEST_FOLDER/naps"
            while [ "$(grep -c nap "$TEST_FOLDER/naps")" -lt 5 ]; do '"$real_sleep"' 0.1; done
            [ ! -f "$TEST_FOLDER/flag.ctrl-c" ] || kill -INT 0 ;;
        *--vmid*) : ;;
        *) echo 100 ;;
    esac'

test_case "ask: spinner during a slow check"
answer_script slow-check proxmox-container.sh $'102||web|\x03' $required_options
tr -d '\n' < "$runs/slow-check/output.raw" > "$test_folder/one-line"
sed '1,/==> Host name/d' "$runs/slow-check/output.raw" > "$test_folder/after-host-name"
check slow-check "exit code 130 after Ctrl-C at the fourth question" has_exit_code 130
check slow-check "a slow check shows a spinner that turns, and it is gone before the next question" \
    file_has "$test_folder/one-line" "$escape\[K[|] Checking.*$escape\[K/ Checking.*$escape\[K[^|/-].*==> System of"
check slow-check "there is a question after the quick check" file_has "$test_folder/after-host-name" "==> Storage for the disk"
check slow-check "a quick check shows no spinner" not file_has "$test_folder/after-host-name" "Checking\.\.\."
check slow-check "the state file has no spinner" not state_file_has "Checking\.\.\."
check slow-check "the state file has the answer" state_file_has "Answer to .Container ID.: 102 (default: 100)$"

test_case "ask: spinner, Ctrl-C leaves nothing"
touch "$test_folder/flag.ctrl-c"
answer_script stopped proxmox-container.sh 102 $required_options
check stopped "exit code 130" has_exit_code 130
check stopped "the spinner was there" file_has "$runs/stopped/output.raw" " Checking\.\.\."
check stopped "the last line says Ctrl-C" shows "You stopped this with Ctrl-C"
check stopped "no process of the script is left" no_process_left
check stopped "the terminal has its old settings" shows "^TTY SAME"

#@ proxmox-container
# The lookup before the second question has a spinner of its own. After it, the lookup goes on until the one of the way back turned again,
# so a sign that ends too early makes this hang. The spinner sleeps 0.1 seconds between two drawings.
reset_system
test_case "ask: one loading sign until the question before is on the screen"
fake sleep '
    [ "$1" != 0.1 ] || echo nap >> "$TEST_FOLDER/naps"
    exec '"$real_sleep"' "$@"'
answer_function going-back shared/questions.sh 'one|two|$|new|y' '
    spinner_turns() {
        : > "$TEST_FOLDER/naps"
        while [ "$(grep -c nap "$TEST_FOLDER/naps")" -lt 5 ]; do sleep 0.2; done
    }
    slow_lookup() {
        busy_start "Looking..."
        spinner_turns
        busy_stop
        [ -z "$say_off" ] || spinner_turns
        log "The lookup is done."
    }
    ask_all() {
        ask First "" check_anything
        first_answer=$answer
        slow_lookup
        ask Second "" check_anything
        second_answer=$answer
        ask_yes "Last?" y
    }
    back_run ask_all "first_answer second_answer"
    echo "got $first_answer $second_answer"'
tr -d '\n\r' < "$runs/going-back/output.raw" | sed 's/.*Last? (Y\/n): [$]//' > "$test_folder/after-back"
check going-back "exit code 0" has_exit_code 0
check going-back "the new answer is used" shows '^got one new$'
check going-back "the sign shows, and its row is clean before the question" \
    file_has "$test_folder/after-back" "Going back\.\.\.$escape\[K[^|/-]*==> Second"
check going-back "the lookup shows no sign of its own then" not file_has "$test_folder/after-back" 'Looking\.\.\.'
check going-back "the lookup has no second log line" shows_times 1 'The lookup is done'

#@ proxmox-container
# \t is Tab and \x7f is Backspace. The $ after a Tab goes back to the second question.
reset_system
test_case "ask: a size in MB or GB"
ask_sizes='
    size_check() { in_range "$1" 16 99999 || echo "not $size_typed $size_unit"; }
    ask_all() {
        ask_size "Size1 of it in MB" 2048 size_check
        first_size=$answer
        ask_size "Size2 of it in MB" 1536 size_check
        second_size=$answer
        ask_size "Size3 of it in MB" 1024 size_check
        third_size=$answer
    }
    back_run ask_all ""
    echo "got $first_size $second_size $third_size"'
answer_function with-tab shared/questions.sh $'4\t\t\t|\t|\t$|\t0|x35\x7f|\t' "$ask_sizes"
check with-tab "exit code 0" has_exit_code 0
check with-tab "the answers are in MB, and Enter takes the default" shows "^got 4096 3072 1024$"
check with-tab "Tab switches to GB, keeps the digits and shows the default in GB" shows "==> Size1 of it in GB \[2\]: 4$"
check with-tab "a default that is no whole number of GB is shown in MB" shows "Size2 of it in GB \[1536 MB\]: $"
check with-tab "the help below the question" shows "^.*\[Tab\] Switch to MB   \[Enter\] Accept   \[[$]\] Back"
check with-tab "a line has the typed size in both units" shows "Size1: '4 GB' ('4096' MB)$"
check with-tab "a line has the default in both units" shows "Size3: '1 GB' ('1024' MB)$"
check with-tab "an error names the unit that was typed" shows "ERROR.*not 0 GB"
check with-tab "the terminal has its old settings" shows "^TTY SAME"

TERM=dumb answer_function simple shared/questions.sh '4096||' "$ask_sizes"
check simple "a simple terminal: exit code 0" has_exit_code 0
check simple "it asks for MB" shows "^got 4096 1536 1024$"
check simple "it does not name Tab" not shows Tab

#@ proxmox-container
# Root and password logins go on, then $ leads back from the last question to the first one, and all of it is answered again.
reset_system
use_proxmox
printf '{"login":"octocat","id":583231,"name":"The Octocat","email":"o@b.c"}' > "$test_folder/flag.profile"
# "stty size" writes the settings back a bit later here, as the stty of Ubuntu 26.04 does. The status line must not undo a question's.
fake stty '
    real_stty=$STORE/tools/stty
    [ "$1" = size ] || exec "$real_stty" "$@"
    settings_read=$("$real_stty" -g)
    "$real_stty" size
    "$STORE/tools/sleep" 0.2
    exec "$real_stty" "$settings_read"'
given_options="--id 100 --system ubuntu-24.04 --template-storage local --storage local-lvm --disk 8 --cores 1 --memory 512 --swap 0 --vlan 1
    --mac-address 02:00:00:00:00:10 --ip dhcp --privileged --start-on-boot --timezone Europe/London --skip shell-profile
    --skip firewall --skip fail2ban --skip auto-updates"

# Usage: results_of RUN. Prints the command in the note, all calls and the last summary.
results_of() {
    note_options "$1"
    sed -E 's#/[^ ]*/keys$#KEYS#' "$runs/$1/calls"
    awk '
        /^  Container ID / { summary = "" }
        /^  [A-Z]/ { summary = summary $0 "\n" }
        /^==> Create the container/ { last_summary = summary }
        END { printf "%s", last_summary }' "$runs/$1/output"
}

test_case "ask: container, back from the last question to the first"
last_answers=(
    two ''             # Host name, bridge
    y octocat y        # Import from GitHub, username, use the profile
    '' '' n            # Scripts, sources of public keys, sudo without a password
    '' '' y            # SSH settings, Git settings, create the container
)
answer_script direct proxmox-container.sh "$(join_answers "${last_answers[@]}")" $required_options $given_options
back_answers=(
    $'$\n'             # The first question has none before it. The Enter right behind the $ answers nothing
    'a$b' one $'\e[B'  # Host name: wrong, then right. Bridge: the second one
    y octocat y '' '' y
    $' \e[B ' ''       # SSH settings: root and password login on. Git settings
    '$' '$' '$' '$' '$' '$' '$' '$' '$' '$'  # From the last question to the first one
    two $'\e[A'        # Host name, bridge: the first one
    '' '' '' '' '' n
    $' \e[B ' '' y     # SSH settings: root and password login off
)
# Without the answers of the run before, as those would be offered first.
rm "$state_folder/proxmox-container-answers.txt"
answer_script back proxmox-container.sh "$(join_answers "${back_answers[@]}")" $required_options $given_options
results_of back > "$test_folder/results"

check direct "exit code 0 with only the last answers" has_exit_code 0
check back "exit code 0 after going back" has_exit_code 0
check back "the calls, the summary and the command in the note are the same as with only the last answers" \
    equals "$(results_of direct)" "$(cat "$test_folder/results")"
check back "no option for a root or password login is left" not file_has "$test_folder/results" "--ssh-allow"
check back "create-user.sh gets the user" file_has "$test_folder/results" "create-user.sh .*--user me"
check back "GitHub is read once" equals 1 "$(grep -c "api.github.com/users/octocat$" "$runs/back/calls")"
check back "one line about that" shows_times 1 "Reading the name"
check back "a \$ inside an answer is a normal character" shows "ERROR.*'a[$]b'\."
check back "the first question says once that there is none before it" shows_times 1 "INFO.*This is the first question"
check back "one line at the start names the key to go back" shows_times 1 "INFO.*Press . to go back"
check back "each \$ goes back to the question before, from the last one to the first" equals \
"Create the container
Git settings
SSH settings
Let 'me' use sudo without a password
Public SSH keys that can log in as 'me'
Scripts to run
Use GitHub profile 'octocat'
GitHub username
Import from your GitHub profile
Network bridge that connects the container
Host name" "$(sed -n '/^==> Create the container/,$p' "$runs/back/output" | sed -n "s/$escape\[?25[hl]//g; s/^==> //p" | head -11 |
    sed "s/?.*//; s/\. .*//; s/ (.*//; s/ \[.*//")"
check back "without a private key on this host, one line says so each time that this part comes" shows_times 2 \
    "INFO.*No private SSH key to copy to 'me': the users on this machine ('proxmox') have none\. .*--add-private-ssh-key"
check back "a typed question has its earlier answer as the default" shows "==> Host name .*\[one\]: two$"
check back "a list has its earlier answer as the default" shows "^  > vmbr1 (default)"
check back "an answer that can be cleared says how" shows "GitHub username. Enter keeps it, none clears it \[octocat\]: $"
check back "a settings table has what was ticked before" shows "^  > \[on\]   Root login"
check back "a list names the key to go back" shows "^\[Up/Down\] Move   \[Enter\] Accept   \[[$]\] Back$"
check back "no log line comes twice while the kept answers are used" \
    shows_times 2 "INFO.*Network bridge that connects the container: "
check back "the line about the profile comes again with its question" equals 3 \
    "$(grep -A3 "Found GitHub profile 'octocat'\." "$runs/back/output" |
        grep -c "Use GitHub profile 'octocat' (The Octocat)? (Y/n): ")"
check direct "the terminal has its old settings with only the last answers" shows "^TTY SAME"
check back "the terminal has its old settings after going back" shows "^TTY SAME"

#@ proxmox-container
# The same way back with every kind of question, with arrow keys and on a simple terminal. $ comes at the first question, at a list and
# at the last question. No full run is needed for it.
reset_system
use_proxmox
test_case "ask: container, back at the first and at the last question"
ask_four='
    ask_all() {
        ask First one check_anything
        first_answer=$answer
        choose Second b "$(printf "a\nb\nc")"
        second_answer=$answer
        ask_yes "Third?" y
        third_answer=$answer
        [ -z "$back" ] || return 0
        echo "Summary: $first_answer $second_answer $third_answer"
        ask_yes "Last?" y
    }
    back_run ask_all "first_answer second_answer third_answer"
    echo "got $first_answer $second_answer $third_answer $answer"'
typed_answers=$(join_answers $'$\n' two '$' '' 1 n '$' y n)
for terminal in xterm dumb; do
    TERM=$terminal answer_function $terminal shared/questions.sh "$typed_answers" "$ask_four"
    check $terminal "$terminal: exit code 0" has_exit_code 0
    check $terminal "$terminal: one line at the start names the key to go back" shows_times 1 "INFO.*Press . to go back"
    check $terminal "$terminal: the first question says once that there is none before it" \
        shows_times 1 "INFO.*This is the first question"
    check $terminal "$terminal: it is asked again, an Enter right behind the \$ answers nothing, and \$ at a list goes back to it" \
        equals "==> First [one]: \$
==> First [one]: two
==> First [two]: " "$(grep "^==> First" "$runs/$terminal/output")"
    check $terminal "$terminal: each typed question has the key above it" \
        equals 7 "$(grep -A1 "^\[[$]\] Back$" "$runs/$terminal/output" | grep -c "^==> \(First\|Third\|Last\).*: ")"
    check $terminal "$terminal: from the last question, only the one before it comes again, with its answer as the default" \
        equals "==> Third? (Y/n): n
==> Last? (Y/n): \$
==> Third? (y/N): y
==> Last? (Y/n): n" "$(grep "^==> \(Third\|Last\)" "$runs/$terminal/output")"
    check $terminal "$terminal: the new answer is in the new summary" \
        equals "Summary: two a 0
Summary: two a 1" "$(grep "^Summary" "$runs/$terminal/output")"
    check $terminal "$terminal: the new answers are used" shows "^got two a 1 0$"
done

echo "$public_key" > "$test_folder/github"
answer_function key-table proxmox-container.sh 'octocat| |$||' '
    ask_all() {
        ask_keys github_fetch "GitHub name or address" check_github
        [ -z "$back" ] || return 0
        key_tick "Keys of me" "$(key_rows GitHub "$github_notes")" "" check_anything
        [ -z "$back" ] || return 0
        ask_yes "Last?" y
    }
    back_run ask_all "github github_keys github_notes"
    echo "got $github, without $key_off"'
check key-table "SSH keys: exit code 0" has_exit_code 0
check key-table "going back to the list of SSH keys shows it again" shows_times 2 "==> Keys of me"
check key-table "the keys are read once" equals 1 "$(grep -c "octocat.keys" "$runs/key-table/calls")"
check key-table "the earlier answers are used, so the key stays unticked" shows "^got octocat, without ssh-ed25519 AAAA"

#@ proxmox-container git
# The copy of a GPG key goes when its answer goes, and nothing stays after Ctrl-C.
reset_system
use_proxmox
fake_gpg
fake runuser '
    while [ "$1" != -- ]; do shift; done
    shift
    exec "$@"'
PATH=$command_path GNUPGHOME=$test_folder/root/home/root/.gnupg gpg --batch --import "$test_folder/gpg-plain"
rm -rf "$test_folder/temporary"
mkdir "$test_folder/temporary"
test_case "ask: container, Ctrl-C after going back leaves nothing"
TMPDIR=$test_folder/temporary answer_script stopped proxmox-container.sh $'||y||y|$|$|$|$|\x03' $required_options \
    $container_options --git-name A --git-email a@b.c --no-git-use-github-ssh --timezone Europe/London --skip shell-profile \
    --skip firewall --skip fail2ban --skip harden-ssh --skip auto-updates
check stopped "exit code 130" has_exit_code 130
check stopped "the GPG key was copied before going back" \
    equals 1 "$(grep -c "export-secret-keys" "$runs/stopped/calls")"
check stopped "no temporary file is left" folder_is_empty "$test_folder/temporary"
check stopped "no process of the script is left" no_process_left
check stopped "the terminal has its old settings" shows "^TTY SAME"
check stopped "no container is made" not called_like "pct create"
check stopped "the last line says Ctrl-C, the stage and that nothing was created" grep -Eq \
    "\[WARN\] \[core\] You stopped this with Ctrl-C after '$time_spent', in stage 2 of 7 \(Questions\)\. Nothing was created\.$" \
    "$runs/stopped/state_file"
check stopped "the screen has that line too" shows "You stopped this with Ctrl-C.*Nothing was created\."
check stopped "the state file does not say Failed" not state_file_has Failed
check stopped "the screen does not say Failed" not shows Failed

#@ proxmox-container
# Two settings for forwarding, and two for the restart time. The key a ticks nothing here, as it does in other lists.
reset_system
use_proxmox
test_case "ask: container, settings that exclude each other"
answer_function all-on proxmox-container.sh $' \e[B \e[B \e[B \e[B \e[B ||5|a\e[B \e[B |04:30' '
    skip=" firewall fail2ban shell-profile" tailscale=0 docker=0 node=0 git=0
    key_file=given github= url= allow_root= allow_password= ssh_port= max_tries= block_forwarding= allow_x11=
    system=ubuntu-24.04 no_reboot= reboot_at= reboot_after= timezone=Europe/London
    host_ssh_read
    ask_settings
    echo "root: $allow_root, password: $allow_password, port: $ssh_port, tries: $max_tries"
    echo "blocked: $block_forwarding, X11: ${allow_x11:-<none>}"
    echo "restart at: $reboot_at, after: ${reboot_after:-<none>}, never: ${no_reboot:-<none>}"'
check all-on "exit code 0" has_exit_code 0
check all-on "the other SSH settings are on" shows "^root: 1, password: 1, port: 22, tries: 5$"
check all-on "blocked forwarding wins over X11 forwarding" shows "^blocked: 1, X11: <none>$"
check all-on "a line says so" shows "INFO.*SSH forwarding is blocked, so X11 forwarding stays off\."
check all-on "a fixed restart time wins over minutes after the update" shows "^restart at: 04:30, after: <none>, never: <none>$"
check all-on "the question for the time names the time zone" shows "as <hour>:<minute> in 'Europe/London' time \[03:45\]: "
check all-on "a line says so for the restart" shows "INFO.*The restart has a fixed time"

#@ proxmox-container
reset_system
use_proxmox
test_case "container: the SSH port of this host is the default"
run_function host-ports proxmox-container.sh '
    verbose=1
    show_port() { host_ssh_read; echo "$1: $host_ssh_port of <$host_ssh_ports>"; }
    sshd() { printf "Port 2222\nPORT 2200\nport 2222\nListenAddress 0.0.0.0:2222\n"; }
    show_port several
    sshd() { return 255; }
    show_port unreadable
    sshd() { command no-sshd-here; }
    show_port missing'
check host-ports "the first of several ports is used, each port once" shows "^several: 2222 of <2222 2200>$"
check host-ports "a debug line says where it comes from" shows "DEBUG.*SSH on host '.*' uses port '2222 2200', so '2222' is the default"
check host-ports "22 when the settings cannot be read" shows "^unreadable: 22 of <>$"
check host-ports "22 without an SSH server" shows "^missing: 22 of <>$"
check host-ports "a debug line says that it is not from this host" shows_times 2 "DEBUG.*Could not read an SSH port of host"

answer_function port-22 proxmox-container.sh '' 'host_ssh_port=22 host_ssh_ports="22 2222"; ask_ssh_port; echo "chosen: $answer"'
check port-22 "with 22 on this host, one row says both, and its other port stays in the table" equals \
"    Port          Used by
  > 22 (default)  Standard port and this machine ('proxmox')
    2222          This machine ('proxmox')
    Other         <none>" "$(grep -A4 "==> SSH port of the container$" "$runs/port-22/output" | sed -n 2,5p)"
check port-22 "Enter takes it" shows "^chosen: 22$"

echo 'Port 2222' >> "$test_folder/root/etc/ssh/sshd_config"
run_script port-2222 proxmox-container.sh --defaults $required_options
check port-2222 "with --defaults, exit code 0" has_exit_code 0
check port-2222 "one line says which port the container gets and why" \
    shows_times 1 "INFO.*SSH port of the container: '2222', the same as on host 'proxmox'\."
check port-2222 "the summary has it" shows "^  SSH port  *2222$"
check port-2222 "harden-ssh.sh gets it" called_like "harden-ssh.sh --defaults --ssh-port 2222 "
check port-2222 "the SSH command at the end has it" shows "^ssh -p 2222 me@"
check port-2222 "the command in the note has it" equals "<2222>" "$(note_options port-2222 | grep -A1 -e "<--ssh-port>" | tail -1)"

run_script port-given proxmox-container.sh --defaults $required_options --ssh-port 22
check port-given "--ssh-port wins" called_like "harden-ssh.sh --defaults --ssh-port 22 "
check port-given "no line about the port of this host" not shows "the same as on host"

#@ proxmox-container
reset_system
use_proxmox
touch "$test_folder/flag.usb-storage"
for storage_name in local usb; do
    echo "$storage_name:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst 1MB" > "$test_folder/flag.templates.$storage_name"
done
# Usage: fake_disk_storages FREE. Three storages for disks. FREE is the free space of nas in KB.
fake_disk_storages() {
    fake pvesm '
        case "$*" in *vztmpl) exec "$STORE/bin-proxmox/pvesm" "$@" ;; esac
        echo "Name Type Status Total Used Available %"
        echo "local dir active 104857600 62914560 41943040 60%"
        echo "nas nfs active 262144000 0 '"$1"' 0%"
        echo "local-lvm lvmthin active 104857600 52428800 52428800 50%"'
}

# That one storage for the template, or a template that is there already, gives no question is in the first two blocks of this file.
test_case "ask: container, storage for the template"
fake_disk_storages 62914560
answer_script needs-download proxmox-container.sh $'\e[B|||||n' $required_options --id 100 --hostname a --system ubuntu-24.10 --disk 8 \
    --cores 1 --memory 512 --swap 0 --bridge vmbr0 --vlan 1 --mac-address 02:00:00:00:00:10 --ip dhcp --privileged --start-on-boot \
    --passwordless-sudo --timezone Europe/London --skip harden-ssh --skip shell-profile --skip firewall --skip fail2ban --skip auto-updates
check needs-download "exit code 1 after the answer no" has_exit_code 1
check needs-download "each row shows the free space with its part of the total" \
    shows "^  > local (default)  dir   50 GB / 100 GB (50%)$"
check needs-download "a template that needs a download goes to the chosen storage" \
    shows "INFO.*Storage to download the template to: usb$"
check needs-download "the summary has that storage" shows "^  Template  *usb:"
check needs-download "the disk goes to the storage with the most free space" shows "^  > nas (default) "
check needs-download "the other storages are in the table" shows "^    local  *dir  *40 GB / 100 GB (40%)$"
check needs-download "the summary has the storage of the disk" shows "^  Disk  *nas, 8 GB$"

fake_disk_storages 52428800
run_function defaults proxmox-container.sh '
    template_storages="local usb"
    available=$(pveam available --section system | awk "{ print \$2 }")
    found_in "$(templates_list)"
    downloaded=$found
    echo "24.04 is on:" $(storages_with ubuntu-24.04)
    echo "used: $(pick_default "$(storages_with ubuntu-24.04)" local)"
    found_in "$(storages rootdir)"
    echo "disk: $(most_free "$found")"'
check defaults "a template can be on both storages" shows "^24.04 is on: local usb$"
check defaults "it is then used from local" shows "^used: local$"
check defaults "local-lvm gets the disk when two storages have the same free space" shows "^disk: local-lvm$"

#@ proxmox-container
reset_system
use_proxmox
# The copy of the summary stops for a while at its last line, to check that all of it is on the screen before the question about it.
fake tee '
    while IFS= read -r line; do
        case $line in "  Extras "*) '"$real_sleep"' 1 ;; esac
        printf "%s\n" "$line"
    done | "$STORE/tools/tee" "$@"'
test_case "ask: container, only the confirm"
answer_script all-given proxmox-container.sh "||n" $required_options $container_options --add-febkosq8-public-ssh-keys \
    --passwordless-sudo --timezone Europe/London --skip shell-profile --skip firewall \
    --skip fail2ban --skip auto-updates --ssh-port 22 --ssh-max-login-tries 3 --ssh-block-forwarding --ssh-allow-root-login \
    --ssh-allow-password-login --docker --docker-without-sudo --node --node-version 24 --pnpm --pm2 --cloudflared \
    --vscode-tunnel --git-name a --git-email a@b.c --git-use-github-ssh
check all-given "exit code 1 after the answer no" has_exit_code 1
check all-given "a warning says that you stopped it, where, and that nothing was created" \
    shows "\[WARN\] \[core\] You stopped this after .*, in stage 2 of 7 (Questions)\. Nothing was created\."
check all-given "no error on the screen" not shows "Failed\|\[ERROR\]"
check all-given "no error in the state file" not state_file_has "Failed\|\[ERROR\]"
check all-given "no container is made" not called_like "pct create"
sed "/Create the container/q" "$runs/all-given/output" > "$test_folder/before-question"
check all-given "the whole summary is shown before the question" file_has "$test_folder/before-question" "^  Extras "
check all-given "a password login is in that summary" file_has "$test_folder/before-question" "^  Password login  *yes"
check all-given "there is no other question" test "$(grep -c "): $" "$runs/all-given/output")" -le 1
for answer_line in "Container ID: '100', from --id" "Disk size in GB: '8', from --disk" \
    "MAC address: '02:00:00:00:00:10', from --mac-address" "Script firewall: 'no', from --skip" \
    "Script git: 'yes', from --git-name" "Script node: 'yes', from --node" "SSH port: '22', from --ssh-port" \
    "X11 forwarding: 'no', from --ssh-block-forwarding" "Docker without sudo: 'yes', from --docker-without-sudo" \
    "Node.js version: '24', from --node-version" "Git email: 'a@b.c', from --git-email"; do
    check all-given "one line for the option that answered: $answer_line" \
        shows_times 1 "\[proxmox-container\] $answer_line\. Not asked\.$"
done
sed -n 's/.*\[proxmox-container\] \([^:]*\):.* Not asked\.$/\1/p' "$runs/all-given/output" | sort | uniq -d > "$test_folder/repeated"
check all-given "no question has two such lines" equals "" "$(cat "$test_folder/repeated")"
