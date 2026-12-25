# Proxmox Setup

## What does this script do?

This folder has scripts that run on a Proxmox host. They need `curl` and must run as root in the Proxmox shell.

| Script | What it does |
| --- | --- |
| [Ubuntu container](#ubuntu-container) | Creates an Ubuntu container and sets it up |

## Ubuntu Container

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/proxmox/ubuntu-container.sh | sh
```

Creates an Ubuntu container, starts it, and runs the [Linux setup](../README.md) and [Ubuntu setup](../ubuntu/README.md) scripts inside it. Before creating anything, it shows every setting and asks you to confirm.

The script asks about each option you leave out, and Enter picks the default. The steps and the extras are checkbox lists. See [Options](../README.md#options) for how the questions work. To set options, add `-s --` and the options to the end of the command. Put your own values in place of `your-name` and the key file:

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/proxmox/ubuntu-container.sh | sh -s -- --user your-name --add-file-public-ssh-keys /root/your-keys.pub
```

Or take the keys from a text file on the web:

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/proxmox/ubuntu-container.sh | sh -s -- --user your-name --add-url-public-ssh-keys https://example.com/keys.pub
```

Add `--defaults` to skip the questions and use the default for everything you leave out. This also happens when there is no terminal. The script then stops if `--user` is missing.

Each run writes a state file on the host, and each step writes its own inside the container. The last lines name both places. See [State files](../README.md#state-files).

The script also writes a note on the container's Summary page in Proxmox, with the command to make it again, the important details and whether the setup finished.

The script never changes a container that already exists. If a step fails, the container is kept, and the error says how to remove it.

### Container options

| Option | Meaning |
| --- | --- |
| `--id ID` | The container ID. By default, the next free ID. |
| `--hostname NAME` | The host name. By default `ubuntu-` and 4 random letters or digits, such as `ubuntu-k3f9`, new each run. |
| `--ubuntu VERSION` | The Ubuntu version, such as `24.04`. By default, the newest long-term (LTS) version Proxmox offers. |
| `--template-storage NAME` | Where the template is kept. By default `local`. |
| `--storage NAME` | Where the disk is kept. By default `local-lvm`. |
| `--disk GB` | The disk size. By default `8`. |
| `--cores N` | CPU cores. By default `2`. |
| `--memory MB` | Memory. By default `2048`. |
| `--swap MB` | Swap. By default `512`. Use `0` for none. |
| `--bridge NAME` | The network bridge. By default `vmbr0`. |
| `--vlan TAG` | The VLAN tag. By default none. |
| `--ip dhcp` or `--ip ADDRESS/BITS` | The address, such as `192.168.1.50/24`. By default `dhcp`. |
| `--gateway ADDRESS` | The gateway. Required with a fixed address. |
| `--dns ADDRESS` | The DNS server, such as `1.1.1.1`. By default, the same as the host. |
| `--privileged` | Makes a privileged container. Root inside it is then root on the host. |
| `--start-on-boot` | Starts the container when Proxmox starts. This is the default. |
| `--no-start-on-boot` | Leaves the container off until you start it. |

The container always has nesting on, because Ubuntu needs it.

### Setup options

| Option | Meaning |
| --- | --- |
| `--user NAME` | The user to create inside the container. Required. |
| `--github-user NAME_OR_URL` | Your GitHub account, by name or `github.com` address. Git gets its public name and email. It adds no SSH keys by itself. |
| `--add-file-public-ssh-keys FILE` | A file on the host with public SSH keys. Root and the user both get them. |
| `--add-github-user-public-ssh-keys` | The public SSH keys of the `--github-user` account. Root and the user both get them. Whoever owns the account can log in, so check the name. |
| `--add-url-public-ssh-keys URL` | The public SSH keys in a text file on the web, one per line. The address must start with `https://`. Root and the user both get them. Whoever controls the address when the script runs decides who can log in. |
| `--add-febkosq8-public-ssh-keys` | Also gives the user Febkosq8's own public SSH keys, using the [SSH key setup](../../ssh/README.md). Febkosq8 can then log in as this user. |
| `--add-private-ssh-key FILE` | Copies this private SSH key from the host to the user's `~/.ssh`, so the user can sign in to other places, such as GitHub. Repeat it for a key of another type. |
| `--passwordless-sudo` | `sudo` never asks the user for a password. Any program the user runs can then become root. |
| `--timezone AREA/CITY` | The time zone. By default, the same as the host. |
| `--ssh-port PORT` | The SSH port. By default `22`. |
| `--ssh-allow-root-login` | Root can log in over SSH too, with an SSH key. With `--ssh-allow-password-login`, a password also works, once you set one for root. |
| `--ssh-allow-password-login` | Users can log in over SSH with a password too. Anyone who can reach the SSH port can then try passwords. |
| `--skip STEP` | Skips a step. Repeat it for more. Steps you can skip: `harden-ssh`, `firewall`, `fail2ban`, `shell-profile`, `login-messages`, `quiet-messages` and `auto-updates`. |
| `--firewall-allow-ports PORT,PORT` | Also opens these ports in the firewall, such as `80,443,51820/udp`. A port is TCP, or UDP with `/udp` behind it. Needs the `firewall` step. |
| `--fail2ban-never-ban ADDRESS` | Fail2Ban never bans this address or range, such as `192.168.1.0/24`. Repeat it for more. Needs the `fail2ban` step. |
| `--auto-updates-reboot-at HH:MM` | Restarts the container at this time when an update needs it, such as `03:30`. By default it never restarts by itself. Needs the `auto-updates` step. |
| `--tailscale` | Installs Tailscale and gives the container `/dev/net/tun`. Needs Proxmox 8.1 or newer. The script waits while you open the sign-in link. |
| `--docker` | Installs Docker. In an unprivileged container this also turns on `keyctl`. |
| `--docker-without-sudo` | The user can run Docker without `sudo`. This gives them root power. Needs `--docker`. |
| `--node` | Installs Node.js for the user. |
| `--node-version VERSION` | The Node.js version, such as `24`. By default, the newest long-term version. Needs `--node`, `--pnpm` or `--pm2`. |
| `--pnpm` | Also installs pnpm. Includes `--node`. |
| `--pm2` | Also installs PM2 and starts it at boot. Includes `--node`. |
| `--cloudflared` | Installs Cloudflared. |
| `--latest-git` | Installs the newest Git from the Git team. |
| `--zsh` | Installs zsh and makes it the user's default shell. Needs the `shell-profile` step. |
| `--git-name NAME` | The name on the user's commits. |
| `--git-email EMAIL` | The email on the user's commits. |
| `--git-use-github-ssh` | Git uses SSH for every GitHub address. The user then needs an SSH key that GitHub knows, for example from `--add-private-ssh-key`. Needs a Git name and email. |
| `--verbose` | Also shows DEBUG lines, here and in every step. |
| `--state-dir DIR` | Writes the state files to `DIR`, on the host and inside the container. By default `/var/log/febkosq8-utils-scripts` on both. Shell profile, Git and Node.js run as the new user, so they always use that user's `~/.local/state/febkosq8-utils-scripts` instead. |

The container's note and the log keep the address of `--add-url-public-ssh-keys`, so do not use one with a secret in it. The options that add keys work together, and a key found in several places is added once.

Public keys let someone log in to the container. The private key lets your user log in elsewhere. Anyone with root in the container or on the host can read the private key.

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

Harden SSH turns off root logins and password logins, unless you use `--ssh-allow-root-login` or `--ssh-allow-password-login`. It always needs at least one of the options that add SSH keys: `--add-file-public-ssh-keys`, `--add-github-user-public-ssh-keys`, `--add-url-public-ssh-keys` or `--add-febkosq8-public-ssh-keys`. Without any of them, add `--skip harden-ssh`. For `--ssh-allow-root-login`, it must be one of the first three, as root does not get Febkosq8's keys.

Git, Shell profile and Node.js run as the user and may call `sudo`. So while one of them runs, the user may use `sudo` without a password. That rule is removed right after each one, even when it fails.

At the end, the script asks you to choose the user's password. With `--passwordless-sudo` it only asks when you also use `--ssh-allow-password-login`. To open a shell in the container from the host, run `pct enter ID`.
