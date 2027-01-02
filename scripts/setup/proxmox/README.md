# Proxmox Setup

## What does this script do?

It runs on the Proxmox host, as root. It makes a new container there with Ubuntu, Debian, Fedora, Rocky Linux or Arch Linux and sets it up, or updates an existing one.

> [!IMPORTANT]
> Run it in the shell of the Proxmox host. It needs `curl` and access to GitHub. Inside a container, VM or other machine, use [Machine setup](../README.md#machine-setup).

| Script | What it does |
| --- | --- |
| [Proxmox container](#proxmox-container) | Runs on the Proxmox host, as root. Makes a new Linux container there and sets it up, or updates an existing one. |

## Proxmox Container

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/proxmox-container.sh | sh -s --
```

**Examples with CLI flags**

```sh
# Show more detail while it runs
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/proxmox-container.sh | sh -s -- --verbose
```

```sh
# Take the public SSH keys from a file on the host
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/proxmox-container.sh | sh -s -- --user <userName> --add-file-public-ssh-keys <pathToPublicKeys>
```

```sh
# Take the public SSH keys from a text file on the web
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/proxmox-container.sh | sh -s -- --user <userName> --add-url-public-ssh-keys <urlToPublicKeys>
```

```sh
# Make a Debian container
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/proxmox-container.sh | sh -s -- --system debian-13
```

```sh
# Ask nothing and use the defaults
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/proxmox-container.sh | sh -s -- --defaults --user <userName> --add-file-public-ssh-keys <pathToPublicKeys>
```

Runs on the Proxmox host, as root. It creates a container there, starts it, and runs the [Linux setup](../README.md) scripts inside it. Before creating anything, it shows a summary of every setting, and you choose `[Create]` or `[Cancel]`.

> [!TIP]
> - The script asks about each option you leave out. Enter picks the default. It does not ask what has only one answer, or where to keep a template that is already downloaded.
> - Press `$` to go back to the question before. It needs no Enter, and neither does `y` or `n`.
> - Below the summary, `[Left/Right]` goes to `[Create]` or `[Cancel]`, and `[Enter]` accepts it. `y` and `n` work too.
> - Press `[Tab]` to type the memory or swap in GB instead of MB.
> - First you tick the scripts to run. Then each of them that has something to set shows one table, such as "SSH settings (1 of 3)". There `[Space]` switches a row and `[Enter]` accepts the table.
> - The box of a setting says `on` or `off`. For a value, such as the SSH port, it says `keep` to use the value shown, or `edit` to be asked for another one right after the table.
> - If you choose two settings that exclude each other, the safer one wins. Blocked SSH forwarding turns X11 forwarding off, and a fixed restart time replaces the minutes after the update.
> - A setting from the command line is not asked again. See [Options](../README.md#options) for how the questions work.
> - To set options, type them at the end of the command, right after `-s --`.
> - Replace the parts in `< >`, with the brackets, by your own values. Only `<none>` is no such part: it shows that there is no value.

Add `--defaults` to skip the questions and use the default for everything you leave out. This also happens when there is no terminal. The script then stops if `--user` is missing.

The script also writes a note on the container's Summary page in Proxmox, with its host name as the title, the important details and a command to make another one like it, without a fixed address and without a MAC address you chose. While the setup runs, or if it stopped, the note says so.

A run has 7 stages, and the last row of the terminal shows the stage, the step and the time.

The script never creates over, removes, resizes or restarts a container that already exists, and never changes its Proxmox settings. If the setup stops halfway, the container is kept, and the last lines show the command that removes it. Keep the window open until the run ends, as closing it stops the setup.

### Set up an existing container again

Give the ID of a container on this host, and the script asks if it should set it up again. If you say yes, it runs [Machine setup](../README.md#machine-setup) inside the container, with its own list of steps, review page and way back to the menu.

```sh
# Set up an existing container again
curl -fsSL https://github.com/febkosq8/utils-scripts/releases/latest/download/proxmox-container.sh | sh -s -- --id <containerId>
```

If the container is stopped, the script asks before it starts it. Only `--user`, `--setup-again`, `--no-system-update`, `--defaults`, `--verbose`, `--state-dir` and `--no-state-file` work with an existing container. For a VM, run Machine setup inside the VM. For a container on another node, run the script on that node.

The state files of that setup are inside the container. At the end the script shows their folder and the command that reads the newest one from the host.

### Container options

| Option | Meaning | Default |
| --- | --- | --- |
| `--id <containerId>` | The container ID. | Next free ID |
| `--system <systemName>` | The [system of the container](#system-of-the-container), such as `ubuntu-26.04`, `debian-13`, `fedora-43`, `rockylinux-10` or `archlinux`. | The newest Ubuntu LTS that Proxmox offers |
| `--hostname <hostName>` | The host name. | The system and 8 random letters or digits, such as `ubuntu-k3f9x2ab` |
| `--template-storage <templateStorageName>` | Where the template is kept. | One that has the template already, or else any that can hold it. Of several, `local` or else the first |
| `--storage <diskStorageName>` | Where the disk is kept. | The one with the most free space. Of equal ones, `local-lvm` or else the first |
| `--disk <sizeInGb>` | The disk size. | `15` GB |
| `--cores <coreCount>` | CPU cores. | `2` |
| `--memory <sizeInMb>` | Memory. | `2048` MB |
| `--swap <sizeInMb>` | Swap. Use `0` for none. | `1024` MB |
| `--bridge <bridgeName>` | The network bridge. | `vmbr0`, or else the first one |
| `--vlan <vlanTag>` | The VLAN tag. | `<none>` |
| `--mac-address <macAddress>` | The MAC address of the network card, such as `02:00:00:00:00:10`. No other container or VM can have it. | Proxmox makes one |
| `--ip dhcp` or `--ip <address>[/<bits>]` | The address, such as `192.168.1.50/24`. Without the bits, `/24` is used. | `dhcp` |
| `--gateway <gatewayAddress>` | The gateway, for a fixed address. Required if no gateway is known for the network and the script cannot ask. | The one that another container or this host uses in the same network |
| `--dns <dnsAddress>` | The DNS server, such as `1.1.1.1`. | Same as the host |
| `--privileged` | Makes a privileged container. | Off |
| `--start-on-boot` | Starts the container when Proxmox starts. | On |
| `--no-start-on-boot` | Leaves the container off until you start it. | Off |

> [!CAUTION]
> With `--privileged`, root inside the container is also root on the host.

The container always has nesting on, because systemd needs it.

### System of the container

The script updates the template list of Proxmox and offers every version of these systems that is in it, for `amd64`. So a new version shows up by itself.

| System | What the setup does differently |
| --- | --- |
| Ubuntu, from 20.04 | Nothing |
| Debian, from 11 | Restarts at the end when the full update worked |
| Fedora | Installs an SSH server first, as the template has none. Restarts at the end when the full update worked |
| Rocky Linux, from 9 | The same as Fedora |
| Arch Linux | Turns off the Landlock sandbox of `pacman` if the host's kernel does not have Landlock on, as `pacman` cannot download without it. Makes the package keys first, then updates everything and starts the SSH server. Restarts at the end when the full update worked. Has no restart settings for automatic updates, as those never restart a container there |

Older versions are left out, as their SSH server cannot read the settings of Harden SSH. The restart at the end is there because only Ubuntu always says if an update needs one.

### Log options

Each run writes a state file on the host, and each step writes its own inside the container. The last lines name both places. See [State files](../README.md#state-files).

For a new container, your answers are saved on the host as the defaults for the next one. The ID, host name, IP address, gateway, MAC address, SSH port and the choice for a privileged container are not saved. See [Answers of the last run](../README.md#answers-of-the-last-run).

| Option | Meaning | Default |
| --- | --- | --- |
| `--verbose` | Shows more detail on screen, such as when each check starts and ends, here and in every step. The state files always have it. | Off |
| `--state-dir <pathToStateFolder>` | Writes the state files to `<pathToStateFolder>`, on the host and inside the container. Shell profile, Git, Node.js and VS Code Tunnel run as the new user, so they always use that user's `~/.local/state/febkosq8-utils-scripts` instead. | `~/.local/state/febkosq8-utils-scripts` |
| `--no-state-file` | Leaves no state files or other logs, on the host or inside the container. Proxmox itself still writes `/var/log/pveam.log`. If a run fails, there is then nothing to look at afterwards. Cannot be used with `--state-dir`. | Off |

### Setup options

| Option | Meaning | Default |
| --- | --- | --- |
| `--user <userName>` | The user to create inside the container. Not a name the system uses itself, such as `games` or `sudo`. | `<none>`, required |
| `--github-user <githubNameOrUrl>` | Your GitHub account, by name or `github.com` address. Git gets its public name and email. It adds no SSH keys by itself. | `<none>` |
| `--add-file-public-ssh-keys <pathToPublicKeys>` | A file on the host with public SSH keys. Root and the user both get them. | `<none>` |
| `--add-github-user-public-ssh-keys` | The public SSH keys of the `--github-user` account. Root and the user both get them. | Off |
| `--add-url-public-ssh-keys <urlToPublicKeys>` | The public SSH keys in a text file on the web, one per line. The address must start with `https://` and open without a sign-in. Root and the user both get them. | `<none>` |
| `--add-febkosq8-public-ssh-keys` | Also gives the user Febkosq8's own public SSH keys, the same ones as the [SSH key setup](../../ssh/README.md). Febkosq8 can then log in as this user. | Off |
| `--add-private-ssh-key <pathToPrivateKey>` | Copies this private SSH key from the host to the user's `~/.ssh`, so the user can sign in to other places, such as GitHub. Repeat it for a key of another type. | `<none>` |
| `--passwordless-sudo` | `sudo` never asks the user for a password. | On |
| `--no-passwordless-sudo` | `sudo` asks the user for a password, which you choose [at the end](#what-is-left-to-do). | Off |
| `--timezone <area>/<city>` | The time zone. If the container does not know it, its own stays. | Same as the host |
| `--ssh-port <sshPort>` | The SSH port. Needs the `harden-ssh` step. | The port that SSH on the host uses, the first if it has more. `22` if that cannot be read |
| `--ssh-allow-root-login` | Root can log in over SSH too, with an SSH key. With `--ssh-allow-password-login`, a password also works, once you set one for root. | Off |
| `--ssh-allow-password-login` | Users can log in over SSH with a password too. | Off |
| `--ssh-max-login-tries <tryCount>` | Login tries per SSH connection, from 1 to 10. Each key your SSH program offers counts as one. | `3` |
| `--ssh-block-forwarding` | Blocks all SSH forwarding, such as tunnels and X11. Not with `--ssh-allow-x11-forwarding`. | Off |
| `--ssh-allow-x11-forwarding` | Shows windows of the container's programs on your own screen. | Off |
| `--skip <stepName>` | Skips a step. Repeat it for more. Steps you can skip: `harden-ssh`, `firewall`, `fail2ban`, `shell-profile`, `login-messages`, `quiet-messages` and `auto-updates`. | `<none>` |
| `--firewall-allow-ports <port>,<port>` | Extra ports that other devices can reach, such as `80` for a website or `80,443,51820/udp` for several. A port is TCP, or UDP with `/udp` behind it. Needs the `firewall` step. | `<none>` |
| `--firewall-interface <interfaceName>` | Where SSH is allowed: `eth0` or `tailscale0`. Repeat it for both. `eth0` must be one of them, so SSH on your main network stays open. | `eth0`, and `tailscale0` with `--tailscale` |
| `--firewall-forward-tailscale` | Adds an allow rule that lets Tailscale devices through the firewall. Only needed when Tailscale's own firewall rules are off, and they are on in a new container. Needs `--tailscale`. | Off |
| `--fail2ban-never-ban <addressOrRange>` | Fail2Ban never bans this address or range, such as `192.168.1.0/24`, on top of the Proxmox host. Repeat it for more. Needs the `fail2ban` step. | Only the Proxmox host: its addresses on the container's bridge and on its default route |
| `--no-fail2ban-never-ban-host` | Fail2Ban can ban the Proxmox host too. | Off |
| `--fail2ban-never-ban-tailscale` | Fail2Ban never bans Tailscale devices, so they can try to log in as often as they want. Needs `--tailscale` and the `fail2ban` step. | Off |
| `--fail2ban-ban-after-failed-logins <failedLoginCount>` | Failed logins before a ban. Needs the `fail2ban` step. | `3` |
| `--fail2ban-ban-duration <banDuration>` | How long a ban lasts, such as `30m`, `1h` or `7d`. Needs the `fail2ban` step. | `1h` |
| `--auto-updates-reboot-after <minuteCount>` | The container restarts by itself this many minutes after the update has finished, from 1 to 1440, only when an update needs it. Needs the `auto-updates` step. | `20` |
| `--auto-updates-reboot-at <hour>:<minute>` | Restarts at this time instead, such as `03:45`, only when an update needs it. Needs the `auto-updates` step. | `<none>` |
| `--auto-updates-no-reboot` | The container never restarts by itself. Use only one of these three. | Off, but always so on Arch Linux |
| `--tailscale` | Installs Tailscale and gives the container `/dev/net/tun`. Needs Proxmox 8.1 or newer. You sign in [at the end](#what-is-left-to-do). | Off |
| `--tailscale-routes <networkRange>,<networkRange>` | Shares these networks with your Tailscale devices, such as `192.168.1.0/24`. Needs `--tailscale`. | `<none>` |
| `--tailscale-exit-node` | Offers the container as an exit node. Needs `--tailscale`. | Off |
| `--tailscale-accept-routes` | The container uses networks that your other devices share. Needs `--tailscale`. | Off |
| `--docker` | Installs Docker. In an unprivileged container this also turns on `keyctl`. | Off |
| `--docker-without-sudo` | The user can run Docker without `sudo`. Needs `--docker`. | On with `--docker` |
| `--no-docker-without-sudo` | The user needs `sudo` to run Docker. | Off |
| `--node` | Installs Node.js for the user. | Off |
| `--node-version <nodeVersion>` | The Node.js version, such as `26`. Needs `--node`, `--pnpm` or `--pm2`. | Newest LTS |
| `--pnpm` | Also installs pnpm. Includes `--node`. | On with `--node` or `--pm2` |
| `--no-pnpm` | Installs Node.js without pnpm. | Off |
| `--pm2` | Also installs PM2 and starts it at boot. Includes `--node`. | Off |
| `--cloudflared` | Installs Cloudflared. | Off |
| `--vscode-tunnel` | Installs Microsoft's program for a VS Code Tunnel, so the user can open the container in VS Code or a browser from anywhere. You sign in [at the end](#what-is-left-to-do). | Off |
| `--zsh` | Installs zsh and makes it the user's default shell. Needs the `shell-profile` step. | On, unless you skip that step |
| `--no-zsh` | Keeps Bash as the user's shell. | Off |
| `--git` | Installs the [newest Git](../README.md#latest-git) for the system, and sets it up for the user. Needs a name and email. | On with `--github-user`, `--git-name`, `--git-email` or `--git-add-private-gpg-key`, or else off |
| `--no-git` | Leaves Git out, also when `--github-user` is there for its SSH keys. | Off |
| `--git-name <gitName>` | The name on the user's commits, and the full name of the user's account if that can hold it. Includes `--git`. | The GitHub account's with `--github-user`, or else the GPG key's, or else none |
| `--git-email <gitEmail>` | The email on the user's commits. Includes `--git`. | The GitHub account's with `--github-user`, or the GPG key's when they differ, or else none |
| `--git-add-private-gpg-key <pathToPrivateGpgKey>` | Copies the private GPG key in this file from the host to the user's keyring, and signs every commit with it. The host needs GnuPG. Includes `--git`. | `<none>` |
| `--git-use-github-ssh` | Git uses SSH for every GitHub address. The user then needs an SSH key that GitHub knows, for example from `--add-private-ssh-key`. Needs `--git`. | On with `--git` and `--add-private-ssh-key`, or else off |
| `--no-git-use-github-ssh` | Git uses each GitHub address as it is. | Off |
| `--setup-again` | Sets up the existing container of `--id` again without asking first. Needed with `--defaults` or without a terminal. | Off |
| `--no-system-update` | Skips the updates inside the container: no full update, and the scripts update and remove no installed packages, with [a few exceptions](../README.md#without-package-updates). Only `curl` and the SSH server, which the setup needs first, can still bring newer versions of what they need. Automatic updates are still turned on, unless you skip `auto-updates`. A new Arch Linux container needs a full update, so Arch is not in the list of systems then, and `--system archlinux` is refused. | Off |
| `--defaults` | Skips the questions and uses the defaults. | Off |
| `-h`, `--help` | Shows the script name, version and options, then stops. | Off |

> [!CAUTION]
> Whoever owns the GitHub account, or controls the web address when the script runs, decides who can log in, so check them first. With `--ssh-allow-password-login`, anyone who can reach the SSH port can try passwords.

The container's note and the log keep the address of `--add-url-public-ssh-keys`, so do not use one with a secret in it. The options that add keys work together, and a key found in several places is added once.

Public keys let someone log in to the container. The private key lets your user log in elsewhere.

The script reads all chosen sources of public keys first. Then it shows one list with every key and its source, and you can untick the ones that you do not want. Enter accepts it. With only options it shows a table and does not ask. The container gets no other key than those: Febkosq8's own list is read again inside it, but only the keys that you ticked can come in. If Febkosq8 removes a key in those few minutes, it does not come in, and you get a warning. The command in the note adds every key of its sources, so the note says it if you left some out.

> [!WARNING]
> Anyone with root in the container or on the host can read the private key, and gets the file of the GPG key. By default the user runs `sudo`, and Docker if it is there, without a password, so any program the user runs can become root. To stop that, use `--no-passwordless-sudo` and `--no-docker-without-sudo`.

Without the option, the script offers to list the private keys in the `~/.ssh` of root and the login users on the host, by path and public key. If there are none, it says so and does not ask. A key that can log in to the host as root has a note in the list, and you get a warning if you choose it, because whoever gets it in the container then controls the host. A key with a passphrase is checked only as far as possible without that passphrase.

Without `--github-user`, the script asks if it should import from your GitHub profile. To suggest your account, it first runs `ssh -T git@github.com` on the host as root, once for each private key directly in the `~/.ssh` of root and the login users, whatever its file name. These are the same keys that it later offers to copy. GitHub then says which account the key belongs to. This changes nothing, and a key with a passphrase is left out. If the keys belong to several accounts, you pick one from a table, or Other to type a name. If no key gives an account, the script says why and looks in the Git settings of root, then of each login user, and takes the first GitHub name. Without one, it suggests none. You confirm the profile before it is used.

With `--github-user`, Git gets the public name and email of that GitHub account, or its noreply address when the email is hidden. `--git-name` and `--git-email` replace them. Without a GitHub account, they come from the GPG key, or else Git needs both. An account that you only name for its SSH keys can be someone else's, so Git gets its name and email only after your yes.

With a GPG key that does not have the GitHub email, Git uses the email of the key. GitHub shows a signed commit as Verified only when its email is in the key and is a verified email of your account.

With Git, the script also offers to copy a GPG key that signs the user's commits. You choose it from the keyrings of root and the login users on the host, or give a key file. For a key with a password, gpg asks for that password in your terminal, and the copy keeps it. The summary and the container's note show only the ID and name of the key. [Git](../README.md#git) says how to make a key file for `--git-add-private-gpg-key`.

### Steps

The steps run in this order. Each one is the normal setup script. None of them asks a question.

| # | Step | Runs | Why here |
| --- | --- | --- | --- |
| 1 | [Base system](../README.md#base-system) | Always | Brings the updates and tools the others need |
| 2 | [Create user](../README.md#create-user) | Always | |
| 3 | [Latest Git](../README.md#latest-git) | With `--git` | Before Git is set up |
| 4 | [Git](../README.md#git) | With `--git` | Needs the user |
| 5 | [Tailscale](../README.md#tailscale) | With `--tailscale` | The firewall allows SSH on it. You sign in at the end |
| 6 | [Harden SSH](../README.md#harden-ssh) | Unless skipped | Needs the user's key, and sets the SSH port |
| 7 | [Firewall](../README.md#firewall) | Unless skipped | Reads the SSH port |
| 8 | [Fail2Ban](../README.md#fail2ban) | Unless skipped | Reads the SSH port |
| 9 | [Shell profile](../README.md#shell-profile) | Unless skipped | Node.js writes to the same files |
| 10 | [Docker](../README.md#docker) | With `--docker` | |
| 11 | [Node.js](../README.md#nodejs) | With `--node` | |
| 12 | [Cloudflared](../README.md#cloudflared) | With `--cloudflared` | |
| 13 | [VS Code Tunnel](../README.md#vs-code-tunnel) | With `--vscode-tunnel` | Needs the user. You sign in at the end |
| 14 | [Login messages](../README.md#login-messages) | Unless skipped | |
| 15 | [Quiet messages](../README.md#quiet-messages) | Unless skipped | |
| 16 | [Automatic updates](../README.md#automatic-updates) | Unless skipped | Late, so its updates do not get in the way |
| 17 | Full update of all packages | Unless `--no-system-update` is given | After all scripts, so everything they installed is up to date |
| 18 | Wrap-up: removes temporary files from the container, restarts it, and writes the script for [what is left to do](#what-is-left-to-do) | Always. The restart and the script only when needed | Last, as only the full update shows if a restart is needed |

After the restart, the setup waits up to 2 minutes until the network works again. If the restart does not work, the setup still finishes, and the end shows the command to run for it.

Harden SSH turns off root logins and password logins, unless you use `--ssh-allow-root-login` or `--ssh-allow-password-login`.

> [!IMPORTANT]
> Harden SSH always needs at least one of the options that add SSH keys: `--add-file-public-ssh-keys`, `--add-github-user-public-ssh-keys`, `--add-url-public-ssh-keys` or `--add-febkosq8-public-ssh-keys`. Without any of them, add `--skip harden-ssh`.

For `--ssh-allow-root-login`, it must be one of the first three, as root does not get Febkosq8's keys.

Git, Shell profile, Node.js and VS Code Tunnel run as the user and may call `sudo`. So with `--no-passwordless-sudo`, the user may still use `sudo` without a password while one of them runs. That rule is removed right after each one, even when it fails.

To open a shell in the container from the host, run `pct enter <containerId>`.

### What is left to do

After you confirm, the script never waits for you. What is left comes at the end, in a colored block with one line to copy and run on the host. That line does these, one after the other, and leaves out what is not needed:

- Sign in to Tailscale, with `--tailscale`. Shared networks and an exit node also need your approval in its admin console.
- Sign in with GitHub or Microsoft for the VS Code Tunnel, and start it, with `--vscode-tunnel`. This runs as the container's user, never as root. You answer Microsoft's licence question yourself. The tunnel has the host name of the container, up to 20 characters, and starts again after a restart.
- Choose the user's password, with `--no-passwordless-sudo` or `--ssh-allow-password-login`.
- Choose root's password, with `--ssh-allow-root-login` and `--ssh-allow-password-login`.

> [!TIP]
> That line runs a small script, `to-do-<containerId>.sh`, in root's `~/.local/state/febkosq8-utils-scripts`. You can run it later or again: it does only what is left, and removes itself when all is done. It holds no password, key or sign-in link. It shows each command before it runs, and keeps a state file like the other scripts, without what you type and without the sign-in link.

It is in your `--state-dir` instead if only root can change that folder. With `--no-state-file` there is no such script, and the list shows plain commands.

> [!WARNING]
> Whoever gets into the user's GitHub or Microsoft account can open this container through the VS Code Tunnel.
