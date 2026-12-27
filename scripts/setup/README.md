# Linux Setup

## What does this script do?

This folder has one small script for each step of setting up a Linux system. Run only the ones you need, in the order below.

They work on systems that use systemd and `apt`, `dnf` or `pacman`, such as Debian, Ubuntu, Kali, Proxmox, Fedora, Rocky Linux and Arch. A script that cannot work on your system says so and stops before it changes anything. To create an Ubuntu container on Proxmox and run all of this inside it, see [Proxmox](./proxmox/README.md).

> [!TIP]
> You can run a script again. It updates its own settings and leaves the rest alone.

## Options

Every setting has an option. The script checks each answer at once, and asks again if something is wrong.

> [!TIP]
> - The script asks about most options you leave out. Enter picks the default. In `(y/N)` the default is the capital letter.
> - It does not ask what it knows already or what has only one answer, but says what it uses. When you run it again, most defaults are what you set before.
> - A list takes one entry: `[Up/Down] Move`, `[Enter] Accept`. A number jumps to that row.
> - A checkbox list takes several: `[Up/Down] Move`, `[Space] Select`, `[Enter] Accept`, `[A] Select all`, `[C] Clear all selection`.
> - On a simple terminal you type the numbers instead. A checkbox list then also takes `all` or `none`.
> - To set options, type them at the end of the command, right after `-s --`.
> - Replace the parts in `< >`, with the brackets, by your own values. Only `<none>` is no such part: it shows that there is no value.

Add `--defaults` to skip the questions and use the default for everything you leave out. This also happens when there is no terminal, such as in automation. The script then stops if a required option is missing. A wrong option always stops it. Cloudflared, VS Code Tunnel, Login messages, Latest Git and Quiet messages have no questions of their own, so they do not take `--defaults`.

Before it asks or changes anything, a script checks the machine and shows each check. If one fails, it stops there.

These options are shared:

| Option | Meaning | Default |
| --- | --- | --- |
| `--defaults` | Skips the questions and uses the defaults. Only for scripts that ask something. | Off |
| `-h`, `--help` | Shows the script name, version and options, then stops. | Off |

## Log options

In a terminal the log lines have colors. To turn them off, put `NO_COLOR=1` right before `sh` in the command.

A line with `[RUN]` shows each command that changes your system, or each file a script writes, right before it happens. Keys and passwords are never in it.

Every script takes these:

| Option | Meaning | Default |
| --- | --- | --- |
| `--verbose` | Shows more detail on screen, such as when each check starts and ends. The state file always has it. | Off |
| `--state-dir <pathToStateFolder>` | Writes the state file to `<pathToStateFolder>`. A new folder is open only to you. A folder that already exists keeps its permissions. If root runs the script and one user controls the folder, the files belong to that user. If several users can change it, the script stops. On Ubuntu that includes folders in `/var/log`. | `~/.local/state/febkosq8-utils-scripts` |
| `--no-state-file` | Leaves no state file or other log on this machine. If a run fails, there is then nothing to look at afterwards. Cannot be used with `--state-dir`. | Off |

## Shared files

Code that several scripts need is in [`shared/`](./shared). A script first downloads the files it needs from this repository into a private temp folder, loads them and deletes them. If one is missing or incomplete, the script stops before it asks or changes anything.

## State files

Unless you give `--no-state-file`, each run writes a state file with everything it printed, the shared files it loaded, the options and answers it got, and its exit code. Use it to see what went wrong. The times are in UTC.

- Where: `~/.local/state/febkosq8-utils-scripts/`, unless you give `--state-dir`. With `sudo` it is in your own home folder too, and the files are yours.
- Name: `<scriptName>-<dateAndTime>_UTC.log`, such as `firewall-25-Dec-2026_17-05-04_UTC.log`.
- Kept: the last 10 runs of each script. Older ones are deleted.

## Order

| # | Script | What it does | Run as |
| --- | --- | --- | --- |
| 1 | [Base system](#base-system) | Updates, basic tools and time sync | root |
| 2 | [Create user](#create-user) | A user with sudo and SSH keys | root |
| 3 | [Latest Git](#latest-git) | The newest Git from a trusted source | root |
| 4 | [Git](#git) | Name, email, signing | your user |
| 5 | [Tailscale](#tailscale) | Private network access | root |
| 6 | [Harden SSH](#harden-ssh) | Own port, limits who can log in | root |
| 7 | [Firewall](#firewall) | Blocks everything except SSH | root |
| 8 | [Fail2Ban](#fail2ban) | Bans repeated failed logins | root |
| 9 | [Shell profile](#shell-profile) | Bash and zsh settings | your user |
| 10 | [Docker](#docker) | Containers | root |
| 11 | [Node.js](#nodejs) | nvm, Node.js, pnpm, PM2 | your user |
| 12 | [Cloudflared](#cloudflared) | Cloudflare Tunnel program | root |
| 13 | [Login messages](#login-messages) | Warning banner and system summary | root |
| 14 | [VS Code Tunnel](#vs-code-tunnel) | Opens this computer in VS Code or a browser from anywhere | your user |
| 15 | [Remote desktop](#remote-desktop) | Open the desktop from another computer | root |
| 16 | [Quiet messages](#quiet-messages) | Hides the welcome text and package news | root |
| 17 | [Automatic updates](#automatic-updates) | Installs updates every day | root |

> [!IMPORTANT]
> The commands need `curl`, `sudo` and access to GitHub. If you are logged in as root and `sudo` is missing, leave the word `sudo` out.

On Arch, run [Base system](#base-system) first, also when you come back later. It updates the package list, which the other scripts need.

## Base System

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/base-system.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/base-system.sh | sudo sh -s -- --verbose
```

```sh
# Set the time zone
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/base-system.sh | sudo sh -s -- --timezone Europe/London
```

```sh
# Ask nothing and use the defaults
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/base-system.sh | sudo sh -s -- --defaults
```

Updates every installed package, installs `sudo`, `vim`, `ping`, `curl`, `wget`, `gnupg`, `htop`, `unzip`, `jq`, `rsync`, `tmux` and `dig`, and turns on time sync. Containers skip time sync, because their host does it. If your system does not offer one of `htop`, `unzip`, `jq`, `rsync`, `tmux` or `dig`, the script shows a warning and goes on without it.

| Option | Meaning | Default |
| --- | --- | --- |
| `--timezone <area>/<city>` | The time zone. | The current one |

## Create User

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/create-user.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/create-user.sh | sudo sh -s -- --verbose
```

```sh
# Take the public SSH keys from a text file on the web
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/create-user.sh | sudo sh -s -- --user <userName> --add-url-public-ssh-keys <urlToPublicKeys>
```

Creates the user, or updates it if it exists. The user can use `sudo` and read system logs. If `sudo` needs a password and the user has none, the script asks for one. If you ran [Harden SSH](#harden-ssh) before, run it again and choose the new user too, or SSH does not let that user in.

| Option | Meaning | Default |
| --- | --- | --- |
| `--user <userName>` | The user to create. It cannot be a name that the system itself uses, such as `www-data`. | `<none>`, required |
| `--full-name <fullName>` | The full name of the user's account. It cannot have a colon, a comma or an equals sign. An existing user also gets it. | `<none>`, and an existing name stays |
| `--github-user <githubNameOrUrl>` | The GitHub account for the option below, by name or `github.com` address. | `<none>` |
| `--add-user-public-ssh-keys <existingUserName>` | Also accept the public SSH keys of this existing user. Keys that only run a command, have an end date or are of the old type `ssh-dss` are left out. | `<none>` |
| `--add-github-user-public-ssh-keys` | Also accept the public SSH keys of the `--github-user` account. | Off |
| `--add-url-public-ssh-keys <urlToPublicKeys>` | Also accept the public SSH keys in a text file on the web, one per line. The address must start with `https://` and open without a sign-in. | `<none>` |
| `--add-febkosq8-public-ssh-keys` | Also accept Febkosq8's own public SSH keys, using the [SSH key setup](../ssh/README.md). Febkosq8 can then log in as this user. | Off |
| `--add-private-ssh-key <pathToPrivateKey>` | Copies this private SSH key to the user's `~/.ssh`, so the user can sign in to other places, such as GitHub. Repeat it for a key of another type. | `<none>` |
| `--passwordless-sudo` | `sudo` never asks for a password. | Off, and stays on when it is on already, also by a rule of a cloud image or a group |
| `--no-passwordless-sudo` | `sudo` asks for a password again. Without one, the user cannot use `sudo`. You get a warning if another rule still wins. | Off |

Public keys let someone log in here. The private key lets your user log in elsewhere. The private key is saved under the usual name for its type, such as `id_ed25519`, so there can be one of each type. The script stops if another key has that name.

> [!WARNING]
> Anyone with root on this system can read the private key. With `--passwordless-sudo`, any program this user runs can become root.

Without the option, the script offers to list the private keys in the `~/.ssh` of root and the other login users, by path and public key. A key that can log in to this system as root has a note in the list, and you get a warning if you choose it. A key with a passphrase is checked only as far as possible without that passphrase.

> [!CAUTION]
> Whoever owns the GitHub account, or controls the web address when the script runs, decides who can log in. So check them first.

The script shows the fingerprint of each key and asks before it adds them. With the options above it does not ask. Only plain public keys are used. Lines with anything in front of the key are left out.

The keys from GitHub and from an address each sit in their own marked block, and running the script again replaces only that block. If they cannot be read, nothing changes. The log keeps the address, so do not use one with a secret in it.

The script does not delete the old default user. To do that, run the command below with the old name, such as `ubuntu`.

> [!CAUTION]
> First log in as the new user from another terminal and check that `sudo` works. Otherwise you can lock yourself out.

```sh
# Delete the old default user
sudo userdel <oldUserName>
```

## Latest Git

**Run** - asks nothing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/latest-git.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/latest-git.sh | sudo sh -s -- --verbose
```

Installs the newest Git from a source that your system trusts:

| System | Where Git comes from |
| --- | --- |
| Ubuntu | The Git team's own package source, which the script adds |
| Debian | Debian's own backports, which the script adds if they have a newer Git |
| Kali, Fedora | The system's own packages |
| Rocky Linux and other RHEL-like systems | The system's own packages, which can be behind the newest release |
| Arch | The system's own packages. This updates the whole system, because Arch does not support updating one package alone |

## Git

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/git.sh | sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/git.sh | sh -s -- --verbose
```

```sh
# Take the name and email from a GitHub account
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/git.sh | sh -s -- --github-user <githubNameOrUrl>
```

```sh
# Import a private GPG key and sign every commit with it
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/git.sh | sh -s -- --git-add-private-gpg-key <pathToPrivateGpgKey>
```

Installs Git if it is missing, and sets your name and email.

| Option | Meaning | Default |
| --- | --- | --- |
| `--github-user <githubNameOrUrl>` | Takes the name and email from this GitHub account, by name or `github.com` address. A hidden email becomes the account's noreply address. | `<none>` |
| `--git-name <gitName>` | The name on your commits. | The GitHub account's with `--github-user`, or else your current Git name, or else the GPG key's. Required without any |
| `--git-email <gitEmail>` | The email on your commits. | The GitHub account's with `--github-user`, or else your current Git email, or else the GPG key's. Required without any |
| `--git-gpg-signing-key <gpgKeyId>` | Signs every commit with this GPG key, which is in your keyring already. | `<none>` |
| `--git-add-private-gpg-key <pathToPrivateGpgKey>` | Imports the private GPG key in this file into your keyring, and signs every commit with it. Installs GnuPG if it is missing. Cannot be used with `--git-gpg-signing-key`. | `<none>` |
| `--git-use-github-ssh` | Uses SSH for every GitHub address, even ones that start with `https://`. | Off |

> [!IMPORTANT]
> With `--git-use-github-ssh`, this system needs an SSH key that GitHub knows.

`--git-name` and `--git-email` replace what the GitHub account has. An email of the GitHub account that is not in your GPG key is replaced by the one of the key, as GitHub would show signed commits as Unverified.

To make a file with your GPG key, run this where the key is now, and delete the file when you are done:

```sh
# Save one private GPG key in a file that only you can read
(umask 077; gpg --armor --export-secret-keys <gpgKeyId> > <pathToPrivateGpgKey>)
```

A key with a password keeps it. The script never asks for that password, but gpg does when you commit. Over SSH that needs `GPG_TTY`, which the [Shell profile](#shell-profile) settings set.

A signing key or GitHub over SSH from an earlier run stays on when you leave the option out. To stop signing, choose `<none>` when the script asks for the key. A key that has expired, is revoked or is not made for signing is refused.

## Tailscale

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/tailscale.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/tailscale.sh | sudo sh -s -- --verbose
```

```sh
# Share a network with your other Tailscale devices
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/tailscale.sh | sudo sh -s -- --tailscale-routes <networkRange>
```

Installs Tailscale, prints a sign-in link and turns on automatic updates.

| Option | Meaning | Default |
| --- | --- | --- |
| `--tailscale-routes <networkRange>,<networkRange>` | Shares these networks with your other Tailscale devices. | `<none>` |
| `--tailscale-exit-node` | Lets your other devices send all their internet traffic through this one. | Off |
| `--tailscale-accept-routes` | Uses networks that other devices share. | Off |
| `--tailscale-sign-in-later` | Does not wait for the sign-in. Shows the command that signs in later and then applies your settings. | Off |

Shared networks and exit nodes also need your approval in the [Tailscale admin console](https://login.tailscale.com/admin/machines).

A sign-in ends after 180 days by default. For a server, open its menu in the admin console and choose **Disable key expiry**.

Settings from an earlier run stay on when you leave the option out. To stop sharing networks:

```sh
# Stop sharing networks
sudo tailscale set --advertise-routes=
```

> [!IMPORTANT]
> A Proxmox container needs `/dev/net/tun` first. In Proxmox, open the container, then **Resources** > **Add** > **Device Passthrough**, and enter `/dev/net/tun`.

## Harden SSH

> [!CAUTION]
> Keep your session open and test from a new terminal, or you can lock yourself out. If your cloud provider has its own firewall, open the port there first, because the script cannot see that one.

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/harden-ssh.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/harden-ssh.sh | sudo sh -s -- --verbose
```

```sh
# Set the port and the user who may log in
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/harden-ssh.sh | sudo sh -s -- --ssh-port <sshPort> --user <userName>
```

```sh
# Let two users log in
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/harden-ssh.sh | sudo sh -s -- --ssh-port <sshPort> --user <userName> --user <userName>
```

```sh
# Put the default SSH settings file of the system back first
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/harden-ssh.sh | sudo sh -s -- --ssh-port <sshPort> --user <userName> --ssh-reset-config
```

Moves SSH to your port, and turns off root logins and password logins, unless you allow them. Only the users you name can log in.

| Option | Meaning | Default |
| --- | --- | --- |
| `--ssh-port <sshPort>` | The SSH port. | `<none>`, required |
| `--user <userName>` | A user who may log in. Repeat the option for more users: `--user <userName> --user <userName>`. | `<none>`, required. The list starts with the user who ran `sudo` ticked, and the users of an earlier run or of a file that is reset |
| `--ssh-allow-root-login` | Root can log in too, with an SSH key. With `--ssh-allow-password-login`, a password also works. | Off |
| `--ssh-allow-password-login` | Users can log in with a password too. | Off |
| `--ssh-max-login-tries <tryCount>` | How many login tries one connection gets, from 1 to 10. Each key your SSH program offers counts as a try, so raise it if you have many keys. | `3` |
| `--ssh-block-forwarding` | Blocks tunnels, agent forwarding and X11 forwarding. VS Code Remote and ProxyJump through this server need forwarding, so they stop working. | Off |
| `--ssh-allow-x11-forwarding` | Lets programs on this server show their windows on your own screen. Cannot be used with `--ssh-block-forwarding`. | Off |
| `--ssh-reset-config` | Puts the default `/etc/ssh/sshd_config` of the system back, and saves a dated copy of yours next to it. Not on Fedora and RHEL, as they keep no default file. | Off. Asked if lines in your file can clash |

> [!CAUTION]
> With `--ssh-allow-password-login`, anyone who can reach the SSH port can try passwords.

Root logins and password logins are off by default, also when you run the script again. With `--defaults`, every option you leave out goes back to its default. In the questions, the port, login tries and forwarding start with what is set now.

The script stops before changing anything if a user has no SSH key, or if a firewall on the system blocks the port. A key with an end date, or one that only runs a command, does not count. With `--ssh-allow-password-login`, a user with a password needs no key.

It also stops, with the old settings in place, if other SSH settings would keep a user out or let in more users, and names the lines to look at. If SSH does not come back on the new port, or if you stop the script before that, it puts the old settings back, also after a reset.

If you changed `/etc/ssh/sshd_config` by hand, your lines can clash with the new settings. The script then shows them in a table and asks if it should put the default file back. A reset removes all of them, also a `Match` block or a `ListenAddress` that you want to keep. Files of others in `/etc/ssh/sshd_config.d` never change.

After you change the port, run [Firewall](#firewall) and [Fail2Ban](#fail2ban) again if you use them.

The settings are in `/etc/ssh/sshd_config.d/00-harden-ssh.conf`. A reset is the only thing that changes `/etc/ssh/sshd_config`.

## Firewall

> [!CAUTION]
> Keep your session open and test SSH from a new terminal. The wrong interface can lock you out.

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/firewall.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/firewall.sh | sudo sh -s -- --verbose
```

```sh
# Also open the ports of a web server
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/firewall.sh | sudo sh -s -- --firewall-allow-ports 80,443
```

Installs UFW, blocks incoming traffic and allows SSH. It reads the port from SSH itself, so run it after you change the port. By default it allows SSH on the main network interface, and on Tailscale if that is installed. On RHEL-like systems such as Rocky Linux, the script also adds EPEL, the extra package source of the Fedora project, because UFW comes from there.

| Option | Meaning | Default |
| --- | --- | --- |
| `--firewall-interface <interfaceName>` | Allow SSH on this interface instead. Repeat it for more. | The main network interface, `tailscale0` if Tailscale is installed, and the interfaces of an earlier run |
| `--firewall-allow-ports <port>,<port>` | Also opens these ports, such as `80,443,51820/udp`. A port is TCP, or UDP with `/udp` behind it. They open on the same interfaces as SSH. | `<none>` |
| `--firewall-forward-tailscale` | Lets Tailscale devices reach the main network. `--tailscale-routes` and `--tailscale-exit-node` work without it, unless you turned off Tailscale's own firewall rules. | Off |

Running it again replaces the rules it added before, so an old port does not stay open. In the questions, only the interfaces of an earlier run, or with an SSH rule of your own, start ticked, so tick `tailscale0` yourself if you added Tailscale later. To close SSH on one, untick it, or name only the ones you want with `--firewall-interface`. To close a port from `--firewall-allow-ports` again, run the script with only the ports you want to keep. To close them all, answer `none`, or run it with `--defaults` and without the option. Other UFW rules stay. Allow any other service you use on another interface, such as the Proxmox dashboard, before you run this. For example:

```sh
# Allow the Proxmox dashboard
sudo ufw allow in on vmbr0 to any port 8006 proto tcp comment 'Proxmox dashboard'
```

> [!WARNING]
> UFW does not block ports that Docker containers publish.

## Fail2Ban

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/fail2ban.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/fail2ban.sh | sudo sh -s -- --verbose
```

```sh
# Never ban an address or range of your own
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/fail2ban.sh | sudo sh -s -- --fail2ban-never-ban <addressOrRange>
```

Bans an address after too many failed SSH logins. By default that is one hour, after three failed logins. Only failed logins within 10 minutes count together. It reads the port from SSH, so run it again if you change the port. On RHEL-like systems, the script also adds the package source EPEL, because Fail2Ban comes from there.

| Option | Meaning | Default |
| --- | --- | --- |
| `--fail2ban-never-ban <addressOrRange>` | Never ban this address or range, such as `192.168.1.0/24`. Repeat it for more. This computer and Tailscale devices are never banned. | `<none>` |
| `--fail2ban-ban-after-failed-logins <failedLoginCount>` | Ban after this many failed logins. | `3` |
| `--fail2ban-ban-duration <banDuration>` | How long a ban lasts, such as `30m`, `1h` or `7d`. | `1h` |

When you run it again, the questions start with what is set now. With `--defaults`, every option you leave out goes back to its default.

> [!NOTE]
> [Harden SSH](#harden-ssh) also makes SSH end a connection after 3 wrong tries, or the number you set there. That is a separate limit, and it bans no one.

## Shell Profile

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/shell-profile.sh | sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/shell-profile.sh | sh -s -- --verbose
```

```sh
# Install zsh and make it the default shell
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/shell-profile.sh | sh -s -- --default-zsh
```

Adds the [Bash settings](./bashrc.bash) to `~/.bashrc`: longer history, Vim as the editor, GPG passwords asked in the terminal, and short commands such as `aup`. `aup` updates all packages and apps and cleans up, on any system with apt, dnf, pacman or Homebrew. It asks nothing except your sudo password, and never restarts the machine. The settings sit in a marked block, and running the script again replaces only that block.

| Option | Meaning | Default |
| --- | --- | --- |
| `--zsh` | Also installs zsh and adds the [zsh settings](./zshrc.zsh) to `~/.zshrc`. | Off |
| `--default-zsh` | Does the same, and makes zsh your default shell. | Off |

If your system does not offer the two zsh plugins, for suggestions and colors, the script shows a warning and installs zsh without them. On RHEL-like systems they are in EPEL.

## Docker

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/docker.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/docker.sh | sudo sh -s -- --verbose
```

```sh
# Let a user run Docker without sudo
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/docker.sh | sudo sh -s -- --user <userName>
```

Installs and starts Docker.

| Option | Meaning | Default |
| --- | --- | --- |
| `--user <userName>` | Lets this user run Docker without `sudo`. | `<none>` |

> [!WARNING]
> Running Docker without `sudo` gives this user the same power as root.

## Node.js

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/node.sh | sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/node.sh | sh -s -- --verbose
```

```sh
# Also install pnpm and PM2
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/node.sh | sh -s -- --pnpm --pm2
```

Installs nvm and the newest long-term version of Node.js for your user. A marked block in `~/.bashrc`, and in `~/.zshrc` when zsh is installed, loads nvm. Running the script again replaces only that block. Each run also updates npm to the newest version that works with this Node.js version, and nvm if it is older than the one this script installs.

> [!IMPORTANT]
> If you use zsh, run this after [Shell Profile](#shell-profile).

Each Node.js version has its own global npm packages. So the script shows the ones you have now, and installs their newest versions in the new Node.js version. Global packages of pnpm are updated too. Old Node.js versions stay. If PM2 starts at boot, it is set to use the new version, and the script shows how to move your running apps.

> [!WARNING]
> Only pnpm and packages whose files match the npm registry come along. Linked packages and those from git or a file are named, so you can add them again yourself.

| Option | Meaning | Default |
| --- | --- | --- |
| `--node-version <nodeVersion>` | Installs this Node.js version instead, such as `26`. | Newest LTS |
| `--node-skip-global-packages` | Does not bring your global packages along or update them. | Off |
| `--pnpm` | Also installs pnpm. | Off |
| `--pm2` | Also installs PM2 and starts it at boot. Run `pm2 save` after you start your apps. | Off |

## Cloudflared

**Run** - asks nothing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/cloudflared.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/cloudflared.sh | sudo sh -s -- --verbose
```

Installs the program only. To sign in and make a tunnel, run `cloudflared tunnel login`.

## Login Messages

**Run** - asks nothing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/login-messages.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/login-messages.sh | sudo sh -s -- --verbose
```

Shows a [warning banner](./login-banner.txt) before login, and a [summary](./login-summary.sh) of the system and its recent alerts after login. If `/etc/ssh/sshrc` already has other content, a dated copy is kept next to it. If a user may not read a log, the summary says so for that log.

## VS Code Tunnel

**Interactive mode** - asks you to sign in.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/vscode-tunnel.sh | sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/vscode-tunnel.sh | sh -s -- --verbose
```

```sh
# Install it now and sign in later
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/vscode-tunnel.sh | sh -s -- --vscode-tunnel-sign-in-later
```

Sets up a [VS Code Tunnel](https://code.visualstudio.com/docs/remote/tunnels), so you can open this computer in VS Code or a browser from anywhere. It installs only Microsoft's small program for tunnels, not the editor, as `~/.local/bin/code`. The download must match Microsoft's SHA-256 checksum. A VS Code that is already installed stays as it is.

You sign in with GitHub or Microsoft, and answer Microsoft's licence question yourself. The tunnel then runs as a service of your user and starts with the computer, also when you are not logged in. Its name is the host name, up to 20 characters. If the tunnel already runs, the script changes nothing. Without a terminal, it only installs the program and shows the commands for the rest.

| Option | Meaning | Default |
| --- | --- | --- |
| `--vscode-tunnel-sign-in-later` | Only installs the program. Shows the commands that sign in and start the tunnel later. | Off |

> [!WARNING]
> Whoever gets into your GitHub or Microsoft account can open this computer as your user through the tunnel.

## Remote Desktop

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/remote-desktop.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/remote-desktop.sh | sudo sh -s -- --verbose
```

```sh
# Open an Xfce desktop to your Tailscale devices only
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/remote-desktop.sh | sudo sh -s -- --user <userName> --remote-desktop-session xfce --remote-desktop-interface tailscale0
```

Installs xRDP on `apt` and `dnf` systems, so you can open a new desktop session with Remote Desktop on port 3389. The desktop itself must already be installed. Running it again with another interface removes the old firewall rule. On RHEL-like systems, the script also adds the package source EPEL, because xRDP comes from there.

It does not work on Arch, which has xRDP only in the AUR. Arch does not check those packages, so the script stops there without changes. GNOME works up to version 48, because newer ones have no session that xRDP can open. Use Xfce there.

| Option | Meaning | Default |
| --- | --- | --- |
| `--user <userName>` | The user who opens the desktop. | `<none>`, required |
| `--remote-desktop-session <desktopName>` | `xfce`, `gnome` or `kde`. | `<none>`, required |
| `--remote-desktop-interface <interfaceName>` | The only network interface that may connect. | `<none>`, required |

> [!WARNING]
> Everyone on the network you pick sees the login screen, so `tailscale0` is the safest choice.

The script stops if the firewall is off, because xRDP listens on every interface.

## Quiet Messages

**Run** - asks nothing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/quiet-messages.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/quiet-messages.sh | sudo sh -s -- --verbose
```

Hides the welcome text of the system at SSH login, such as `Welcome to Ubuntu`. On Arch this also hides it when you log in at the machine itself. On Ubuntu it also hides the Ubuntu Pro news that `apt` shows. The other systems have no such news.

## Automatic Updates

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/auto-updates.sh | sudo sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/auto-updates.sh | sudo sh -s -- --verbose
```

```sh
# Restart at half past four at night
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/auto-updates.sh | sudo sh -s -- --auto-updates-reboot-at 04:30
```

```sh
# Restart one hour after the update has finished
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/auto-updates.sh | sudo sh -s -- --auto-updates-reboot-after 60
```

```sh
# Never restart by itself
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/auto-updates.sh | sudo sh -s -- --auto-updates-no-reboot
```

Installs updates every day at 03:00, in the system's time zone. It starts at a random moment up to 15 minutes later, so not all your systems start at the same time. If the system was off then, it updates when it is on again. Running this script starts no update.

| Option | Meaning | Default |
| --- | --- | --- |
| `--auto-updates-reboot-after <minuteCount>` | Restarts the system this many minutes after the update has finished, from 1 to 1440, only when an update needs it. | `20` |
| `--auto-updates-reboot-at <hour>:<minute>` | Restarts the system at this time instead, such as `03:45`, only when an update needs it. | Not used |
| `--auto-updates-no-reboot` | Never restarts the system by itself. | Off |

Use only one of these three options.

> [!WARNING]
> The system restarts by itself 20 minutes after the update has finished, only when an update needs it. All apps then stop for a short time. To stop a planned restart, run `sudo shutdown -c`.

An update that runs in the day, such as after the system was off at night, also restarts the system in the day. With `--auto-updates-reboot-at`, it waits for the next time you gave.

It never restarts when no update needs it. Each system uses its own way:

| System | What installs the updates | Settings |
| --- | --- | --- |
| `apt` | `unattended-upgrades` | `/etc/apt/apt.conf.d/52auto-updates` |
| `dnf` | `dnf-automatic` | `/etc/dnf/automatic.conf`. The script keeps a dated copy of your old one |
| `pacman` | A service of this script, `auto-updates` | `/etc/systemd/system/auto-updates.service` |

On `apt` systems, only the system's own packages update by themselves. Packages from added sources, such as Docker, Cloudflared or the Git team's Git, do not. For those, run `sudo apt update && sudo apt upgrade` now and then.

On Arch, updates sometimes need a step by hand, so read the [Arch news](https://archlinux.org/news/) now and then. There, only a new kernel leads to a restart.
