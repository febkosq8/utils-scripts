#!/bin/bash
# Test cases: --uninstall of the network tools. What the scripts made goes, and what is the user's own stays.
# See network.sh for the other cases of these scripts.

etc_folder=$test_folder/root/etc

#@ tailscale
reset_system
fake_installed tailscale tailscale
forwarding_file=$etc_folder/sysctl.d/99-tailscale.conf
touch "$test_folder/flag.firewall-on"
echo '# fus: network forwarding for Tailscale' > "$forwarding_file"

test_case "tailscale --uninstall: not when SSH is open over Tailscale only"
echo 'ufw allow in on tailscale0 to any port 22 proto tcp' > "$test_folder/flag.firewall-rules"
run_script only-way-in tailscale.sh --uninstall
check only-way-in "exit code 1" has_exit_code 1
check only-way-in "an error says why" shows "ERROR.*over Tailscale only.*Nothing was removed"
check only-way-in "no package goes" not called_like "^apt-get"
check only-way-in "the service does not stop" not called_like "disable --now"
echo 'ufw allow from 100.64.0.0/10 to any port 22 proto tcp' > "$test_folder/flag.firewall-rules"
run_script only-its-addresses tailscale.sh --uninstall
check only-its-addresses "the addresses of Tailscale count as Tailscale" shows "ERROR.*over Tailscale only"
echo 'ufw allow 80/tcp' > "$test_folder/flag.firewall-rules"
run_script no-rule tailscale.sh --uninstall
check no-rule "without a rule for SSH, Tailscale can be the only way in" shows "ERROR.*over Tailscale only"

test_case "tailscale --uninstall"
echo 'ufw allow in on eth0 to any port 22 proto tcp' >> "$test_folder/flag.firewall-rules"
sign_in_folder=$test_folder/root/var/lib/tailscale
mkdir -p "$sign_in_folder"
run_script removed tailscale.sh --uninstall
check removed "exit code 0" has_exit_code 0
check removed "the service stops before the package goes" called_before "systemctl disable --now tailscaled.service" \
    "apt-get -o DPkg::Lock::Timeout=120 remove -y tailscale"
check removed "our forwarding file is gone" not test -e "$forwarding_file"
check removed "without a question the sign-in stays" test -d "$sign_in_folder"
fake_installed tailscale tailscale
answer_script sign-in-deleted tailscale.sh 'n' --uninstall
check sign-in-deleted "the default is to keep it" shows "Keep the sign-in of Tailscale on this device?.*(Y/n): "
check sign-in-deleted "after a no it is gone" not test -e "$sign_in_folder"
run_script without-uninstall tailscale.sh --delete-data
check without-uninstall "the option needs --uninstall" shows "ERROR.*--delete-data needs --uninstall"

test_case "tailscale --uninstall: not when the SSH port cannot be read"
fake_installed tailscale tailscale
fake sshd 'exit 1'
run_script unknown-port tailscale.sh --uninstall
check unknown-port "exit code 1" has_exit_code 1
check unknown-port "an error says why" shows "ERROR.*Could not read the SSH port.*Nothing was removed"
check unknown-port "no package goes" not called_like "^apt-get"

#@ fail2ban
use_system fedora dnf
fake_installed fail2ban-client fail2ban-server
rm "$test_folder/bin/sshd"
touch "$etc_folder/fail2ban/jail.local"
echo '# fus: Fail2Ban settings for SSH' > "$etc_folder/fail2ban/jail.d/zz-sshd.local"
test_case "fail2ban --uninstall: with dnf, and without an SSH server"
run_script removed fail2ban.sh --uninstall
check removed "exit code 0" has_exit_code 0
check removed "the package goes" called "dnf --setopt=clean_requirements_on_remove=False remove -y fail2ban-server"
check removed "our settings are gone" not test -e "$etc_folder/fail2ban/jail.d/zz-sshd.local"
check removed "your own settings stay" test -e "$etc_folder/fail2ban/jail.local"

#@ cloudflared
use_system arch pacman
fake_installed cloudflared cloudflared
test_case "cloudflared --uninstall: with pacman"
run_script removed cloudflared.sh --uninstall
check removed "exit code 0" has_exit_code 0
check removed "the service of the tunnel goes before the package" called_before "cloudflared service uninstall" \
    "pacman -R --noconfirm cloudflared"

test_case "cloudflared --uninstall --delete-data: the folder of the caller goes as the caller"
user_data=$test_folder/root/home/me/.cloudflared
mkdir -p "$etc_folder/cloudflared" "$user_data"
fake_installed cloudflared cloudflared
SUDO_USER=me FEBKOSQ8_SETUP_STEPS=uninstall:cloudflared run_script kept cloudflared.sh --uninstall
check kept "in a run of setup-machine it stays without the option" test -d "$user_data"
fake_installed cloudflared cloudflared
SUDO_USER=me run_script deleted cloudflared.sh --uninstall --delete-data
check deleted "exit code 0" has_exit_code 0
check deleted "the folder in /etc is gone" not test -e "$etc_folder/cloudflared"
check deleted "the folder of the caller is gone" not test -e "$user_data"
check deleted "root did not do that itself" called "runuser -u me -- rm -rf $user_data"

#@ remote-desktop
# It also works with the firewall off and without a desktop.
reset_system
fake_installed xrdp xrdp xorgxrdp
printf '%s\n' "ufw allow in on eth0 to any port 3389 proto tcp comment 'fus: Remote Desktop over eth0'" \
    "ufw allow in on eth1 to any port 3389 proto tcp comment 'mine'" > "$test_folder/flag.firewall-rules"
printf '%s\n' '#!/bin/sh' '# fus: Remote Desktop session' > "$test_folder/root/home/me/.xsession"
echo mine > "$test_folder/root/home/ubuntu/.xsession"
test_case "remote-desktop --uninstall"
run_script removed remote-desktop.sh --uninstall
check removed "exit code 0" has_exit_code 0
check removed "both packages go" called "apt-get -o DPkg::Lock::Timeout=120 remove -y xrdp xorgxrdp"
check removed "only our firewall rule goes" equals "ufw delete allow in on eth0 to any port 3389 proto tcp" \
    "$(grep '^ufw delete' "$runs/removed/calls")"
check removed "our session file is gone" not test -e "$test_folder/root/home/me/.xsession"
check removed "a copy of it is saved" test -e "$(echo "$test_folder"/root/home/me/.xsession.*_UTC.bak)"
check removed "a session file of your own stays" test -e "$test_folder/root/home/ubuntu/.xsession"
