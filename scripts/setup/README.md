# Linux Setup

## What does this script do?

This folder has one small script for each step of setting up a Linux system. Run only the ones you need, in the order below.

They work on systems that use systemd and `apt`, `dnf` or `pacman`, such as Debian, Ubuntu, Kali, Proxmox, Fedora and Arch. Scripts that only make sense on Ubuntu are in [Ubuntu](./ubuntu/README.md). To create an Ubuntu container on Proxmox and run all of this inside it, see [Proxmox](./proxmox/README.md).

> [!TIP]
> You can run a script again. It updates its own settings and leaves the rest alone.

## Options

Every setting has an option. The script checks each answer at once, and asks again if something is wrong.

> [!TIP]
> - The script asks about each option you leave out. Enter picks the default.
> - A numbered list takes the number of one entry.
> - A checkbox list takes several. The arrow keys move, Space ticks and Enter accepts. On a simple terminal you type the numbers instead.
> - To set options, add `-s --` and the options to the end of the command.
> - Replace the parts in `< >`, with the brackets, by your own values.

**With options** - asks only for what is missing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/base-system.sh | sudo sh -s -- --timezone Europe/London
```

**No questions** - add `--defaults` to skip the questions and use the default for everything you leave out. This also happens when there is no terminal, such as in automation. The script then stops if a required option is missing. A wrong option always stops it. Cloudflared, VS Code, Login messages, Latest Git and Quiet messages ask nothing, so they do not take `--defaults`.

Before it asks or changes anything, a script checks the machine and shows each check. If one fails, it stops there.

These options are shared:

| Option | Meaning | Default |
| --- | --- | --- |
| `--defaults` | Skips the questions and uses the defaults. Only for scripts that ask something. | Off |
| `-h`, `--help` | Shows the script name, version and options, then stops. | Off |

## Log options

Every script takes these:

| Option | Meaning | Default |
| --- | --- | --- |
| `--verbose` | Shows more detail on screen, such as when each check starts and ends. The state file always has it. | Off |
| `--state-dir <pathToStateFolder>` | Writes the state file to `<pathToStateFolder>`. A new folder is open only to you. A folder that already exists keeps its permissions, so pick one that no other user controls. | `/var/log/febkosq8-utils-scripts` as root, `~/.local/state/febkosq8-utils-scripts` as a user |
| `--no-state-file` | Leaves no state file or other log on this machine. If a run fails, there is then nothing to look at afterwards. Cannot be used with `--state-dir`. | Off |

**With more detail** - shows more on screen, here for Base system.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/base-system.sh | sudo sh -s -- --verbose
```

## Shared files

Code that several scripts need is in [`shared/`](./shared). A script first downloads the files it needs from this repository into a private temp folder, loads them and deletes them. If one is missing or incomplete, the script stops before it asks or changes anything.

## State files

Unless you give `--no-state-file`, each run writes a state file with everything it printed, the shared files it loaded, the options and answers it got, and its exit code. Use it to see what went wrong. The times are in UTC.

- Where: `/var/log/febkosq8-utils-scripts/` as root, or `~/.local/state/febkosq8-utils-scripts/` as a user, unless you give `--state-dir`.
- Name: `<scriptName>-<dateAndTime>_UTC.log`, such as `firewall-25-Dec-2026_17-05-04_UTC.log`. `<scriptName>-latest.log` points at the newest one.
- Kept: the last 10 runs of each script. Older ones are deleted.

## Order

| # | Script | What it does | Run as |
| --- | --- | --- | --- |
| 1 | [Base system](#base-system) | Updates, basic tools and time sync | root |
| 2 | [Create user](#create-user) | A user with sudo and SSH keys | root |
| 3 | [Git](#git) | Name, email, signing | your user |
| 4 | [Tailscale](#tailscale) | Private network access | root |
| 5 | [Harden SSH](#harden-ssh) | Own port, limits who can log in | root |
| 6 | [Firewall](#firewall) | Blocks everything except SSH | root |
| 7 | [Fail2Ban](#fail2ban) | Bans repeated failed logins | root |
| 8 | [Shell profile](#shell-profile) | Bash and zsh settings | your user |
| 9 | [Docker](#docker) | Containers | root |
| 10 | [Node.js](#nodejs) | nvm, Node.js, pnpm, PM2 | your user |
| 11 | [Cloudflared](#cloudflared) | Cloudflare Tunnel program | root |
| 12 | [Login messages](#login-messages) | Warning banner and system summary | root |
| 13 | [VS Code](#vs-code) | Code editor | root |
| 14 | [Remote desktop](#remote-desktop) | Open the desktop from another computer | root |

> [!IMPORTANT]
> The commands need `curl`, `sudo` and access to GitHub. If you are logged in as root and `sudo` is missing, leave the word `sudo` out.

## Base System

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/base-system.sh | sudo sh
```

Updates every installed package, installs `sudo`, `vim`, `ping`, `curl`, `wget`, `gnupg`, `htop`, `unzip`, `jq`, `rsync`, `tmux` and `dig`, and turns on time sync. Containers skip time sync, because their host does it. If your system does not offer one of `htop`, `unzip`, `jq`, `rsync`, `tmux` or `dig`, the script shows a warning and goes on without it.

| Option | Meaning | Default |
| --- | --- | --- |
| `--timezone <area>/<city>` | The time zone. | The current one |

## Create User

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/create-user.sh | sudo sh
```

Creates the user, or updates it if it exists. The user can use `sudo` and read system logs. If `sudo` needs a password and the user has none, the script asks for one.

| Option | Meaning | Default |
| --- | --- | --- |
| `--user <userName>` | The user to create. | None, required |
| `--github-user <githubNameOrUrl>` | The GitHub account for the option below, by name or `github.com` address. | None |
| `--add-user-public-ssh-keys <existingUserName>` | Also accept the public SSH keys of this existing user. | None |
| `--add-github-user-public-ssh-keys` | Also accept the public SSH keys of the `--github-user` account. | Off |
| `--add-url-public-ssh-keys <urlToPublicKeys>` | Also accept the public SSH keys in a text file on the web, one per line. The address must start with `https://`. | None |
| `--add-febkosq8-public-ssh-keys` | Also accept Febkosq8's own public SSH keys, using the [SSH key setup](../ssh/README.md). Febkosq8 can then log in as this user. | Off |
| `--add-private-ssh-key <pathToPrivateKey>` | Copies this private SSH key to the user's `~/.ssh`, so the user can sign in to other places, such as GitHub. Repeat it for a key of another type. | None |
| `--passwordless-sudo` | `sudo` never asks for a password. | Off |

Public keys let someone log in here. The private key lets your user log in elsewhere. The private key is saved under the usual name for its type, such as `id_ed25519`, so there can be one of each type. The script stops if another key has that name.

> [!WARNING]
> Anyone with root on this system can read the private key. With `--passwordless-sudo`, any program this user runs can become root.

Without the option, the script offers to list the private keys in the `~/.ssh` of root and the login users, by path and public key. A key that can log in to this system as root is left out. If you give such a key yourself, you get a warning. A key with a passphrase is checked only as far as possible without that passphrase.

To take the keys from a file on the web:

**With options** - asks only for what is missing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/create-user.sh | sudo sh -s -- --user <userName> --add-url-public-ssh-keys <urlToPublicKeys>
```

> [!CAUTION]
> Whoever owns the GitHub account, or controls the web address when the script runs, decides who can log in. So check them first.

The script shows the fingerprint of each key and asks before it adds them. With the options above it does not ask. Only plain public keys are used. Lines with anything in front of the key are left out.

The keys from GitHub and from an address each sit in their own marked block, and running the script again replaces only that block. If they cannot be read, nothing changes. The log keeps the address, so do not use one with a secret in it.

The script does not delete the old default user. To do that, run the command below with the old name, such as `ubuntu`.

> [!CAUTION]
> First log in as the new user from another terminal and check that `sudo` works. Otherwise you can lock yourself out.

**Remove** - deletes the old default user.

```sh
sudo userdel <oldUserName>
```

## Git

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/git.sh | sh
```

Installs Git if it is missing, and sets your name and email.

| Option | Meaning | Default |
| --- | --- | --- |
| `--github-user <githubNameOrUrl>` | Takes the name and email from this GitHub account, by name or `github.com` address. A hidden email becomes the account's noreply address. | None |
| `--git-name <gitName>` | The name on your commits. | The GitHub account's with `--github-user`, or else your current Git name. Required without either |
| `--git-email <gitEmail>` | The email on your commits. | The GitHub account's with `--github-user`, or else your current Git email. Required without either |
| `--git-gpg-signing-key <gpgKeyId>` | Signs every commit with this GPG key. Import the key first with `gpg --import <pathToGpgKey>`. | None |
| `--git-use-github-ssh` | Uses SSH for every GitHub address, even ones that start with `https://`. | Off |

> [!IMPORTANT]
> With `--git-use-github-ssh`, this system needs an SSH key that GitHub knows.

`--git-name` and `--git-email` replace what the GitHub account has.

## Tailscale

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/tailscale.sh | sudo sh
```

Installs Tailscale, prints a sign-in link and turns on automatic updates.

| Option | Meaning | Default |
| --- | --- | --- |
| `--tailscale-routes <networkRange>,<networkRange>` | Shares these networks with your other Tailscale devices. | None |
| `--tailscale-exit-node` | Lets your other devices send all their internet traffic through this one. | Off |
| `--tailscale-accept-routes` | Uses networks that other devices share. | Off |

Shared networks and exit nodes also need your approval in the [Tailscale admin console](https://login.tailscale.com/admin/machines).

> [!IMPORTANT]
> A Proxmox container needs `/dev/net/tun` first. In Proxmox, open the container, then **Resources** > **Add** > **Device Passthrough**, and enter `/dev/net/tun`.

## Harden SSH

> [!CAUTION]
> Keep your session open and test from a new terminal, or you can lock yourself out. If your cloud provider has its own firewall, open the port there first, because the script cannot see that one.

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/harden-ssh.sh | sudo sh
```

Moves SSH to your port, and turns off root logins and password logins, unless you allow them. Only the users you name can log in.

| Option | Meaning | Default |
| --- | --- | --- |
| `--ssh-port <sshPort>` | The SSH port. | None, required |
| `--user <userName>` | A user who may log in. Repeat it for more users. | None, required. The list starts with the user who ran `sudo` ticked |
| `--ssh-allow-root-login` | Root can log in too, with an SSH key. With `--ssh-allow-password-login`, a password also works. | Off |
| `--ssh-allow-password-login` | Users can log in with a password too. | Off |

> [!CAUTION]
> With `--ssh-allow-password-login`, anyone who can reach the SSH port can try passwords.

Root logins and password logins are off by default, and running the script again without these options turns them off again.

The script stops before changing anything if a user has no SSH key, or if a firewall on the system blocks the port. If SSH does not come back on the new port, it puts the old settings back. With `--ssh-allow-password-login`, a user with a password needs no key.

The settings are in `/etc/ssh/sshd_config.d/00-harden-ssh.conf`.

## Firewall

> [!CAUTION]
> Keep your session open and test SSH from a new terminal. The wrong interface can lock you out.

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/firewall.sh | sudo sh
```

Installs UFW, blocks incoming traffic and allows SSH. It reads the port from SSH itself, so run it after you change the port. By default it allows SSH on the main network interface, and on Tailscale if that is installed.

| Option | Meaning | Default |
| --- | --- | --- |
| `--firewall-interface <interfaceName>` | Allow SSH on this interface instead. Repeat it for more. | The main network interface, and `tailscale0` if Tailscale is installed |
| `--firewall-allow-ports <port>,<port>` | Also opens these ports, such as `80,443,51820/udp`. A port is TCP, or UDP with `/udp` behind it. They open on the same interfaces as SSH. | None |
| `--firewall-forward-tailscale` | Lets Tailscale devices reach the main network. Needed for `--tailscale-routes` and `--tailscale-exit-node`. | Off |

Running it again replaces the rules it added before, so an old port or interface does not stay open. To close a port from `--firewall-allow-ports` again, run the script with only the ports you want to keep, or without the option to close them all. Other UFW rules stay. Allow any other service you use on another interface, such as the Proxmox dashboard, before you run this. For example:

**Allow one port** - your own rule, here for the Proxmox dashboard.

```sh
sudo ufw allow in on vmbr0 to any port 8006 proto tcp comment 'Proxmox dashboard'
```

> [!WARNING]
> UFW does not block ports that Docker containers publish.

## Fail2Ban

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/fail2ban.sh | sudo sh
```

Bans an address after too many failed SSH logins. By default that is one hour, after three failed logins. Only failed logins within 10 minutes count together. It reads the port from SSH, so run it again if you change the port.

| Option | Meaning | Default |
| --- | --- | --- |
| `--fail2ban-never-ban <addressOrRange>` | Never ban this address or range, such as `192.168.1.0/24`. Repeat it for more. This computer and Tailscale devices are never banned. | None |
| `--fail2ban-ban-after-failed-logins <failedLoginCount>` | Ban after this many failed logins. | `3` |
| `--fail2ban-ban-duration <banDuration>` | How long a ban lasts, such as `30m`, `1h` or `7d`. | `1h` |

> [!NOTE]
> [Harden SSH](#harden-ssh) also makes SSH end a connection after 3 wrong tries. That is a separate limit, and it bans no one.

## Shell Profile

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/shell-profile.sh | sh
```

Adds the [Bash settings](./bashrc.bash) to `~/.bashrc`: longer history, Vim as the editor, and short commands such as `aup` to update the system. They sit in a marked block, and running the script again replaces only that block.

| Option | Meaning | Default |
| --- | --- | --- |
| `--zsh` | Also installs zsh and adds the [zsh settings](./zshrc.zsh) to `~/.zshrc`. | Off |
| `--default-zsh` | Does the same, and makes zsh your default shell. | Off |

## Docker

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/docker.sh | sudo sh
```

Installs and starts Docker.

| Option | Meaning | Default |
| --- | --- | --- |
| `--user <userName>` | Lets this user run Docker without `sudo`. | None |

> [!WARNING]
> Running Docker without `sudo` gives this user the same power as root.

## Node.js

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/node.sh | sh
```

Installs nvm and the newest long-term version of Node.js for your user. A marked block in `~/.bashrc`, and in `~/.zshrc` when zsh is installed, loads nvm. Running the script again replaces only that block.

> [!IMPORTANT]
> If you use zsh, run this after [Shell Profile](#shell-profile).

| Option | Meaning | Default |
| --- | --- | --- |
| `--node-version <nodeVersion>` | Installs this Node.js version instead, such as `24`. | Newest LTS |
| `--pnpm` | Also installs pnpm. | Off |
| `--pm2` | Also installs PM2 and starts it at boot. Run `pm2 save` after you start your apps. | Off |

## Cloudflared

**Run** - asks nothing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/cloudflared.sh | sudo sh
```

Installs the program only. To sign in and make a tunnel, run `cloudflared tunnel login`.

## Login Messages

**Run** - asks nothing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/login-messages.sh | sudo sh
```

Shows a [warning banner](./login-banner.txt) before login, and a [summary](./login-summary.sh) of the system and its recent alerts after login. If `/etc/ssh/sshrc` already has other content, a dated copy is kept next to it.

## VS Code

**Run** - asks nothing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/vscode.sh | sudo sh
```

Installs VS Code on `apt` and `dnf` systems. To open this computer from a browser, run `code tunnel` as your own user.

## Remote Desktop

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/remote-desktop.sh | sudo sh
```

Installs xRDP on `apt` and `dnf` systems, so you can open a new desktop session with Remote Desktop on port 3389. The desktop itself must already be installed. Running it again with another interface removes the old firewall rule.

| Option | Meaning | Default |
| --- | --- | --- |
| `--user <userName>` | The user who opens the desktop. | None, required |
| `--remote-desktop-session <desktopName>` | `xfce`, `gnome` or `kde`. | None, required |
| `--remote-desktop-interface <interfaceName>` | The only network interface that may connect. | None, required |

> [!WARNING]
> Everyone on the network you pick sees the login screen, so `tailscale0` is the safest choice.

The script stops if the firewall is off, because xRDP listens on every interface.
