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
curl -fsSL https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/setup/proxmox/ubuntu-container.sh | sh -s -- --user your-name --ssh-key-file /root/your-keys.pub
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
| `--privileged` | Makes a privileged container. Root inside it is then root on the host. |
| `--start-on-boot` | Starts the container when Proxmox starts. This is the default. |
| `--no-start-on-boot` | Leaves the container off until you start it. |

The container always has nesting on, because Ubuntu needs it.

### Setup options

| Option | Meaning |
| --- | --- |
| `--user NAME` | The user to create inside the container. Required. |
| `--ssh-key-file FILE` | A file on the host with SSH public keys. Root and the user both get them. |
| `--github-keys NAME` | The SSH keys of this GitHub account, by name or `github.com` address. Root and the user both get them. Whoever owns the account can log in, so check the name. |
| `--add-keys` | Also gives the user Febkosq8's keys, using the [SSH key setup](../../ssh/README.md). |
| `--passwordless-sudo` | `sudo` never asks the user for a password. Any program the user runs can then become root. |
| `--timezone AREA/CITY` | The time zone. By default, the same as the host. |
| `--ssh-port PORT` | The SSH port. By default `22`. |
| `--skip STEP` | Skips a step. Repeat it for more. Steps you can skip: `harden-ssh`, `firewall`, `fail2ban`, `shell-profile`, `login-messages`, `quiet-messages` and `auto-updates`. |
| `--tailscale` | Installs Tailscale and gives the container `/dev/net/tun`. Needs Proxmox 8.1 or newer. The script waits while you open the sign-in link. |
| `--docker` | Installs Docker. In an unprivileged container this also turns on `keyctl`. |
| `--node` | Installs Node.js for the user. |
| `--pnpm` | Also installs pnpm. Includes `--node`. |
| `--pm2` | Also installs PM2 and starts it at boot. Includes `--node`. |
| `--cloudflared` | Installs Cloudflared. |
| `--latest-git` | Installs the newest Git from the Git team. |
| `--zsh` | Installs zsh and makes it the user's default shell. Needs the `shell-profile` step. |
| `--git-name NAME` | The name on the user's commits. Git is set up only when you give this. |
| `--git-email EMAIL` | The email on the user's commits. Required with `--git-name`. |
| `--verbose` | Also shows DEBUG lines, here and in every step. |
| `--state-dir DIR` | Writes the state files to `DIR`, on the host and inside the container. By default `/var/log/febkosq8-utils-scripts` on both. Shell profile, Git and Node.js run as the new user, so they always use that user's `~/.local/state/febkosq8-utils-scripts` instead. |

### Steps

The steps run in this order. Each one is the normal setup script. The ones that ask questions run with `--defaults`.

| # | Step | Runs | Why here |
| --- | --- | --- | --- |
| 1 | [Base system](../README.md#base-system) | Always | Brings the updates and tools the others need |
| 2 | [Latest Git](../ubuntu/README.md#latest-git) | With `--latest-git` | Before Git is set up |
| 3 | [Create user](../README.md#create-user) | Always | |
| 4 | [Git](../README.md#git) | With `--git-name` | Needs the user |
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

Harden SSH turns off password logins, so it needs `--ssh-key-file`, `--github-keys` or `--add-keys`. Without any of them, add `--skip harden-ssh`.

Git, Shell profile and Node.js run as the user and may call `sudo`. So while one of them runs, the user may use `sudo` without a password. That rule is removed right after each one, even when it fails.

At the end, the script asks you to choose the user's password, unless you used `--passwordless-sudo`. To open a shell in the container from the host, run `pct enter ID`.
