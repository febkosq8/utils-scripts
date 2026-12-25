# Proxmox Setup

## What does this script do?

This folder has scripts that run on a Proxmox host.

> [!IMPORTANT]
> They need `curl` and access to GitHub, and must run as root in the Proxmox shell.

| Script | What it does |
| --- | --- |
| [Ubuntu container](#ubuntu-container) | Creates an Ubuntu container and sets it up |

## Ubuntu Container

**Interactive mode** - asks for the settings.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/proxmox/ubuntu-container.sh | sh
```

Creates an Ubuntu container, starts it, and runs the [Linux setup](../README.md) and [Ubuntu setup](../ubuntu/README.md) scripts inside it. Before creating anything, it shows every setting and asks you to confirm.

> [!TIP]
> - The script asks about each option you leave out. Enter picks the default.
> - The steps and the extras are checkbox lists. See [Options](../README.md#options) for how the questions work.
> - To set options, add `-s --` and the options to the end of the command.
> - Replace the parts in `< >`, with the brackets, by your own values.

**With options** - takes the SSH keys from a file on the host, and asks only for what is missing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/proxmox/ubuntu-container.sh | sh -s -- --user <userName> --add-file-public-ssh-keys <pathToPublicKeys>
```

**With options** - takes the SSH keys from a text file on the web, and asks only for what is missing.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/proxmox/ubuntu-container.sh | sh -s -- --user <userName> --add-url-public-ssh-keys <urlToPublicKeys>
```

**No questions** - add `--defaults` to skip the questions and use the default for everything you leave out. This also happens when there is no terminal. The script then stops if `--user` is missing.

The script also writes a note on the container's Summary page in Proxmox, with the command to make it again, the important details and whether the setup finished.

The script never changes a container that already exists. If a step fails, the container is kept, and the error says how to remove it.

### Container options

| Option | Meaning | Default |
| --- | --- | --- |
| `--id <containerId>` | The container ID. | Next free ID |
| `--hostname <hostName>` | The host name. | `ubuntu-` and 8 random letters or digits, such as `ubuntu-k3f9x2ab` |
| `--ubuntu <ubuntuVersion>` | The Ubuntu version, such as `24.04`. | Newest LTS that Proxmox offers |
| `--template-storage <templateStorageName>` | Where the template is kept. | `local`, or else the first one that can hold templates |
| `--storage <diskStorageName>` | Where the disk is kept. | `local-lvm`, or else the first one that can hold disks |
| `--disk <sizeInGb>` | The disk size. | `8` GB |
| `--cores <coreCount>` | CPU cores. | `2` |
| `--memory <sizeInMb>` | Memory. | `2048` MB |
| `--swap <sizeInMb>` | Swap. Use `0` for none. | `512` MB |
| `--bridge <bridgeName>` | The network bridge. | `vmbr0`, or else the first one |
| `--vlan <vlanTag>` | The VLAN tag. | None |
| `--ip dhcp` or `--ip <address>/<bits>` | The address, such as `192.168.1.50/24`. | `dhcp` |
| `--gateway <gatewayAddress>` | The gateway. | None, required with a fixed address |
| `--dns <dnsAddress>` | The DNS server, such as `1.1.1.1`. | Same as the host |
| `--privileged` | Makes a privileged container. | Off |
| `--start-on-boot` | Starts the container when Proxmox starts. | On |
| `--no-start-on-boot` | Leaves the container off until you start it. | Off |

> [!CAUTION]
> With `--privileged`, root inside the container is also root on the host.

The container always has nesting on, because Ubuntu needs it.

### Log options

Each run writes a state file on the host, and each step writes its own inside the container. The last lines name both places. See [State files](../README.md#state-files).

| Option | Meaning | Default |
| --- | --- | --- |
| `--verbose` | Shows more detail on screen, such as when each check starts and ends, here and in every step. The state files always have it. | Off |
| `--state-dir <pathToStateFolder>` | Writes the state files to `<pathToStateFolder>`, on the host and inside the container. Shell profile, Git and Node.js run as the new user, so they always use that user's `~/.local/state/febkosq8-utils-scripts` instead. | `/var/log/febkosq8-utils-scripts` |
| `--no-state-file` | Leaves no state files or other logs, on the host or inside the container. If a run fails, there is then nothing to look at afterwards. Cannot be used with `--state-dir`. | Off |

**With more detail** - asks for the settings and shows more on screen.

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/proxmox/ubuntu-container.sh | sh -s -- --verbose
```

### Setup options

| Option | Meaning | Default |
| --- | --- | --- |
| `--user <userName>` | The user to create inside the container. | None, required |
| `--github-user <githubNameOrUrl>` | Your GitHub account, by name or `github.com` address. Git gets its public name and email. It adds no SSH keys by itself. | None |
| `--add-file-public-ssh-keys <pathToPublicKeys>` | A file on the host with public SSH keys. Root and the user both get them. | None |
| `--add-github-user-public-ssh-keys` | The public SSH keys of the `--github-user` account. Root and the user both get them. | Off |
| `--add-url-public-ssh-keys <urlToPublicKeys>` | The public SSH keys in a text file on the web, one per line. The address must start with `https://`. Root and the user both get them. | None |
| `--add-febkosq8-public-ssh-keys` | Also gives the user Febkosq8's own public SSH keys, using the [SSH key setup](../../ssh/README.md). Febkosq8 can then log in as this user. | Off |
| `--add-private-ssh-key <pathToPrivateKey>` | Copies this private SSH key from the host to the user's `~/.ssh`, so the user can sign in to other places, such as GitHub. Repeat it for a key of another type. | None |
| `--passwordless-sudo` | `sudo` never asks the user for a password. | Off |
| `--timezone <area>/<city>` | The time zone. | Same as the host |
| `--ssh-port <sshPort>` | The SSH port. | `22` |
| `--ssh-allow-root-login` | Root can log in over SSH too, with an SSH key. With `--ssh-allow-password-login`, a password also works, once you set one for root. | Off |
| `--ssh-allow-password-login` | Users can log in over SSH with a password too. | Off |
| `--skip <stepName>` | Skips a step. Repeat it for more. Steps you can skip: `harden-ssh`, `firewall`, `fail2ban`, `shell-profile`, `login-messages`, `quiet-messages` and `auto-updates`. | None |
| `--firewall-allow-ports <port>,<port>` | Also opens these ports in the firewall, such as `80,443,51820/udp`. A port is TCP, or UDP with `/udp` behind it. Needs the `firewall` step. | None |
| `--fail2ban-never-ban <addressOrRange>` | Fail2Ban never bans this address or range, such as `192.168.1.0/24`. Repeat it for more. Needs the `fail2ban` step. | None |
| `--auto-updates-reboot-at <hour>:<minute>` | Restarts the container at this time when an update needs it, such as `03:30`. Needs the `auto-updates` step. | Never |
| `--tailscale` | Installs Tailscale and gives the container `/dev/net/tun`. Needs Proxmox 8.1 or newer. The script waits while you open the sign-in link. | Off |
| `--docker` | Installs Docker. In an unprivileged container this also turns on `keyctl`. | Off |
| `--docker-without-sudo` | The user can run Docker without `sudo`. Needs `--docker`. | Off |
| `--node` | Installs Node.js for the user. | Off |
| `--node-version <nodeVersion>` | The Node.js version, such as `24`. Needs `--node`, `--pnpm` or `--pm2`. | Newest LTS |
| `--pnpm` | Also installs pnpm. Includes `--node`. | Off |
| `--pm2` | Also installs PM2 and starts it at boot. Includes `--node`. | Off |
| `--cloudflared` | Installs Cloudflared. | Off |
| `--latest-git` | Installs the newest Git from the Git team. | Off |
| `--zsh` | Installs zsh and makes it the user's default shell. Needs the `shell-profile` step. | Off |
| `--git-name <gitName>` | The name on the user's commits. | The GitHub account's with `--github-user`, or else none and Git is not set up |
| `--git-email <gitEmail>` | The email on the user's commits. | The GitHub account's with `--github-user`, or else none and Git is not set up |
| `--git-use-github-ssh` | Git uses SSH for every GitHub address. The user then needs an SSH key that GitHub knows, for example from `--add-private-ssh-key`. Needs a Git name and email. | Off |
| `--defaults` | Skips the questions and uses the defaults. | Off |
| `-h`, `--help` | Shows the script name, version and options, then stops. | Off |

> [!CAUTION]
> Whoever owns the GitHub account, or controls the web address when the script runs, decides who can log in, so check them first. With `--ssh-allow-password-login`, anyone who can reach the SSH port can try passwords.

The container's note and the log keep the address of `--add-url-public-ssh-keys`, so do not use one with a secret in it. The options that add keys work together, and a key found in several places is added once.

Public keys let someone log in to the container. The private key lets your user log in elsewhere.

> [!WARNING]
> Anyone with root in the container or on the host can read the private key. With `--passwordless-sudo` or `--docker-without-sudo`, any program the user runs can become root.

Without the option, the script offers to list the private keys in the `~/.ssh` of root and the login users on the host, by path and public key. A key that can log in to the host as root is left out, because whoever gets it in the container then controls the host. If you give such a key yourself, you get a warning. A key with a passphrase is checked only as far as possible without that passphrase.

With `--github-user`, Git gets the public name and email of that GitHub account, or its noreply address when the email is hidden. `--git-name` and `--git-email` replace them, and without a GitHub account Git is set up only when you give both.

### Steps

The steps run in this order. Each one is the normal setup script. The ones that ask questions run with `--defaults`.

| # | Step | Runs | Why here |
| --- | --- | --- | --- |
| 1 | [Base system](../README.md#base-system) | Always | Brings the updates and tools the others need |
| 2 | [Latest Git](../ubuntu/README.md#latest-git) | With `--latest-git` | Before Git is set up |
| 3 | [Create user](../README.md#create-user) | Always | |
| 4 | [Git](../README.md#git) | With a Git name and email | Needs the user |
| 5 | [Tailscale](../README.md#tailscale) | With `--tailscale` | The firewall looks for it |
| 6 | [Harden SSH](../README.md#harden-ssh) | Unless skipped | Needs the user's key, and sets the SSH port |
| 7 | [Firewall](../README.md#firewall) | Unless skipped | Reads the SSH port |
| 8 | [Fail2Ban](../README.md#fail2ban) | Unless skipped | Reads the SSH port |
| 9 | [Shell profile](../README.md#shell-profile) | Unless skipped | Node.js writes to the same files |
| 10 | [Docker](../README.md#docker) | With `--docker` | |
| 11 | [Node.js](../README.md#nodejs) | With `--node` | |
| 12 | [Cloudflared](../README.md#cloudflared) | With `--cloudflared` | |
| 13 | [Login messages](../README.md#login-messages) | Unless skipped | |
| 14 | [Quiet messages](../ubuntu/README.md#quiet-messages) | Unless skipped | |
| 15 | [Automatic updates](../ubuntu/README.md#automatic-updates) | Unless skipped | Last, so its `apt` runs do not get in the way |

Harden SSH turns off root logins and password logins, unless you use `--ssh-allow-root-login` or `--ssh-allow-password-login`.

> [!IMPORTANT]
> Harden SSH always needs at least one of the options that add SSH keys: `--add-file-public-ssh-keys`, `--add-github-user-public-ssh-keys`, `--add-url-public-ssh-keys` or `--add-febkosq8-public-ssh-keys`. Without any of them, add `--skip harden-ssh`.

For `--ssh-allow-root-login`, it must be one of the first three, as root does not get Febkosq8's keys.

Git, Shell profile and Node.js run as the user and may call `sudo`. So while one of them runs, the user may use `sudo` without a password. That rule is removed right after each one, even when it fails.

At the end, the script asks you to choose the user's password. With `--passwordless-sudo` it only asks when you also use `--ssh-allow-password-login`. To open a shell in the container from the host, run `pct enter <containerId>`.
