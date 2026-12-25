# Linux Setup

## What does this script do?

This folder has one small script for each step of setting up a Linux system. Run only the ones you need, in the order below.

They work on systems that use systemd and `apt`, `dnf` or `pacman`, such as Debian, Ubuntu, Kali, Proxmox, Fedora and Arch. Scripts that only make sense on Ubuntu are in [Ubuntu](./ubuntu/README.md). To create an Ubuntu container on Proxmox and run all of this inside it, see [Proxmox](./proxmox/README.md).

You can run a script again. It updates its own settings and leaves the rest alone.

## Options

Every setting has an option. The script asks about each one you leave out, and Enter picks the default. It checks each answer at once, and asks again if something is wrong.

- A numbered list takes the number of one entry.
- A checkbox list takes several. The arrow keys move, Space ticks and Enter accepts. On a simple terminal you type the numbers instead.

To set options, add `-s --` and the options to the end of the command:

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/base-system.sh | sudo sh -s -- --timezone Europe/London
```

Add `--defaults` to skip the questions and use the default for everything you leave out. This also happens when there is no terminal, such as in automation. The script then stops if a required option is missing. A wrong option always stops it. Cloudflared, VS Code, Login messages, Latest Git and Quiet messages ask nothing, so they do not take `--defaults`.

Every script also takes these options:

| Option | Meaning |
| --- | --- |
| `--verbose` | Also shows DEBUG lines. They always go into the state file. |
| `--state-dir DIR` | Writes the state file to `DIR`. A new folder is open only to you. A folder that already exists keeps its permissions, so pick one that no other user controls. By default `/var/log/febkosq8-utils-scripts` as root, or `~/.local/state/febkosq8-utils-scripts` as a user. |
| `-h`, `--help` | Shows the script name, version and options, then stops. |

## State files

Each run writes a state file with everything it printed, the options and answers it got, and its exit code. Use it to see what went wrong.

- Where: `/var/log/febkosq8-utils-scripts/` as root, or `~/.local/state/febkosq8-utils-scripts/` as a user, unless you give `--state-dir`.
- Name: `SCRIPT-DD-Mon-YYYY_HH-MM-SS.log`, such as `firewall-25-Dec-2026_01-15-30.log`. `SCRIPT-latest.log` points at the newest one.
- Kept: the last 10 runs of each script. Older ones are deleted.

## Order

| # | Script | What it does | Run as |
| --- | --- | --- | --- |
| 1 | [Base system](#base-system) | Updates, basic tools and time sync | root |
| 2 | [Create user](#create-user) | A user with sudo and SSH keys | root |
| 3 | [Git](#git) | Name, email, signing | your user |
| 4 | [Tailscale](#tailscale) | Private network access | root |
| 5 | [Harden SSH](#harden-ssh) | Own port, key logins only | root |
| 6 | [Firewall](#firewall) | Blocks everything except SSH | root |
| 7 | [Fail2Ban](#fail2ban) | Bans repeated failed logins | root |
| 8 | [Shell profile](#shell-profile) | Bash and zsh settings | your user |
| 9 | [Docker](#docker) | Containers | root |
| 10 | [Node.js](#nodejs) | nvm, Node.js, pnpm, PM2 | your user |
| 11 | [Cloudflared](#cloudflared) | Cloudflare Tunnel program | root |
| 12 | [Login messages](#login-messages) | Warning banner and system summary | root |
| 13 | [VS Code](#vs-code) | Code editor | root |
| 14 | [Remote desktop](#remote-desktop) | Open the desktop from another computer | root |

The commands need `curl` and `sudo`. If you are logged in as root and `sudo` is missing, leave the word `sudo` out.

## Base System

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/base-system.sh | sudo sh
```

Updates every installed package, installs `sudo`, `vim`, `ping`, `curl`, `wget` and `gnupg`, and turns on time sync. Containers skip time sync, because their host does it.

| Option | Meaning |
| --- | --- |
| `--timezone AREA/CITY` | The time zone. By default it stays the same. |

## Create User

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/create-user.sh | sudo sh
```

Creates the user, or updates it if it exists. The user can use `sudo` and read system logs. If `sudo` needs a password and the user has none, the script asks for one.

| Option | Meaning |
| --- | --- |
| `--user NAME` | The user to create. Required. |
| `--copy-keys-from USER` | Also accept the SSH keys of this existing user. |
| `--github-keys NAME` | Also accept the SSH keys of this GitHub account. Takes the name or its `github.com` address. |
| `--add-keys` | Also accept Febkosq8's keys, using the [SSH key setup](../ssh/README.md). |
| `--passwordless-sudo` | `sudo` never asks for a password. Any program this user runs can then become root. |

Whoever owns the GitHub account can log in, so check the name. The script shows the fingerprint of each key and asks before it adds them. With `--github-keys` it does not ask. The keys sit in a marked block, and running the script again replaces only that block. If GitHub cannot be read, nothing changes.

The script does not delete the old default user. First log in as the new user from another terminal and check that `sudo` works. Then run this, with the old name in place of `ubuntu`:

```sh
sudo userdel ubuntu
```

## Git

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/git.sh | sh
```

Installs Git if it is missing, and sets your name and email.

| Option | Meaning |
| --- | --- |
| `--name NAME` | The name on your commits. Required. |
| `--email EMAIL` | The email on your commits. Required. |
| `--signing-key ID` | Signs every commit with this GPG key. Import the key first with `gpg --import KEY_FILE`. |
| `--github-ssh` | Uses SSH for every GitHub address, even ones that start with `https://`. This system then needs an SSH key that GitHub knows. |

## Tailscale

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/tailscale.sh | sudo sh
```

Installs Tailscale, prints a sign-in link and turns on automatic updates.

| Option | Meaning |
| --- | --- |
| `--routes RANGE,RANGE` | Shares these networks with your other Tailscale devices. |
| `--exit-node` | Lets your other devices send all their internet traffic through this one. |
| `--accept-routes` | Uses networks that other devices share. |

Shared networks and exit nodes also need your approval in the [Tailscale admin console](https://login.tailscale.com/admin/machines).

A Proxmox container needs `/dev/net/tun` first. In Proxmox, open the container, then **Resources** > **Add** > **Device Passthrough**, and enter `/dev/net/tun`.

## Harden SSH

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/harden-ssh.sh | sudo sh
```

Moves SSH to your port, and turns off root logins and password logins. Only the users you name can log in.

| Option | Meaning |
| --- | --- |
| `--port PORT` | The SSH port. Required. |
| `--user NAME` | A user who may log in. Required. Repeat it for more users. |

The script stops before changing anything if a user has no SSH key, or if a firewall on the system blocks the port. If SSH does not come back on the new port, it puts the old settings back.

If your cloud provider has its own firewall, open the port there first. The script cannot see that one.

Keep your session open and test from a new terminal. The settings are in `/etc/ssh/sshd_config.d/00-harden-ssh.conf`.

## Firewall

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/firewall.sh | sudo sh
```

Installs UFW, blocks incoming traffic and allows SSH. It reads the port from SSH itself, so run it after you change the port. By default it allows SSH on the main network interface, and on Tailscale if that is installed.

| Option | Meaning |
| --- | --- |
| `--interface NAME` | Allow SSH on this interface instead. Repeat it for more. |
| `--forward-tailscale` | Lets Tailscale devices reach the main network. Needed for `--routes` and `--exit-node`. |

Running it again replaces the rules it added before, so an old port or interface does not stay open. Other UFW rules stay. Allow any other service you use, such as the Proxmox dashboard, before you run this. For example:

```sh
sudo ufw allow in on vmbr0 to any port 8006 proto tcp comment 'Proxmox dashboard'
```

UFW does not block ports that Docker containers publish.

## Fail2Ban

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/fail2ban.sh | sudo sh
```

Bans an address for one hour after three failed SSH logins in ten minutes. It reads the port from SSH, so run it again if you change the port.

| Option | Meaning |
| --- | --- |
| `--ignore ADDRESS` | Never ban this address or range, such as `192.168.1.0/24`. Repeat it for more. This computer and Tailscale devices are always ignored. |

## Shell Profile

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/shell-profile.sh | sh
```

Adds the [Bash settings](./bashrc.bash) to `~/.bashrc`: longer history, Vim as the editor, and short commands such as `aup` to update the system. They sit in a marked block, and running the script again replaces only that block.

| Option | Meaning |
| --- | --- |
| `--zsh` | Also installs zsh and adds the [zsh settings](./zshrc.zsh) to `~/.zshrc`. |
| `--default-zsh` | Does the same, and makes zsh your default shell. |

## Docker

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/docker.sh | sudo sh
```

Installs and starts Docker.

| Option | Meaning |
| --- | --- |
| `--user NAME` | Lets this user run Docker without `sudo`. This gives them the same power as root. |

## Node.js

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/node.sh | sh
```

Installs nvm and the newest long-term version of Node.js for your user. A marked block in `~/.bashrc`, and in `~/.zshrc` when zsh is installed, loads nvm. Running the script again replaces only that block. Run it after [Shell Profile](#shell-profile) if you use zsh.

| Option | Meaning |
| --- | --- |
| `--node-version VERSION` | Installs this Node.js version instead, such as `24`. |
| `--pnpm` | Also installs pnpm. |
| `--pm2` | Also installs PM2 and starts it at boot. Run `pm2 save` after you start your apps. |

## Cloudflared

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/cloudflared.sh | sudo sh
```

Installs the program only. To sign in and make a tunnel, run `cloudflared tunnel login`.

## Login Messages

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/login-messages.sh | sudo sh
```

Shows a [warning banner](./login-banner.txt) before login, and a [summary](./login-summary.sh) of the system and its recent alerts after login. If `/etc/ssh/sshrc` already has other content, a dated copy is kept next to it.

## VS Code

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/vscode.sh | sudo sh
```

Installs VS Code on `apt` and `dnf` systems. To open this computer from a browser, run `code tunnel` as your own user.

## Remote Desktop

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/remote-desktop.sh | sudo sh
```

Installs xRDP on `apt` and `dnf` systems, so you can open a new desktop session with Remote Desktop on port 3389. The desktop itself must already be installed. Running it again with another interface removes the old firewall rule.

| Option | Meaning |
| --- | --- |
| `--user NAME` | The user who opens the desktop. Required. |
| `--desktop NAME` | `xfce`, `gnome` or `kde`. Required. |
| `--interface NAME` | The only network interface that may connect. Required. Everyone on that network sees the login screen, so `tailscale0` is the safest choice. |

The script stops if the firewall is off, because xRDP listens on every interface.
