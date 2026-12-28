# fus: .bashrc settings - start
# Managed by fus: https://github.com/febkosq8/utils-scripts
# Manual changes between the start and end line will be lost at the next sync run.

# Load time. The clock starts here and stops right before the first prompt, so blocks added later in this file count too.
if [[ $- == *i* ]]; then
  load_start=${EPOCHREALTIME//[^0-9]/}
fi

# Locale. Category overrides are cleared so a missing one does not break tools such as manpath.
if locale -a 2>/dev/null | grep -qi '^en_US.utf-\?8$'; then
  export LANG="en_US.UTF-8"
else
  export LANG="C.UTF-8"
fi
unset LANGUAGE LC_ALL LC_CTYPE LC_NUMERIC LC_TIME LC_COLLATE LC_MONETARY LC_MESSAGES LC_PAPER LC_NAME LC_ADDRESS LC_TELEPHONE LC_MEASUREMENT LC_IDENTIFICATION

# Command history
export HISTCONTROL=ignoreboth
export HISTSIZE=5000
export HISTFILESIZE=10000
export HISTTIMEFORMAT="%d-%b-%Y %H:%M:%S %Z "
export PROMPT_COMMAND='history -a; history -c; history -r'
shopt -s cmdhist
shopt -s histappend

# Editor
export EDITOR=vim
export VISUAL=vim
export SYSTEMD_EDITOR=vim

# GPG asks for the password of a key in this terminal, such as for a signed commit over SSH.
if [ -t 0 ]; then
  GPG_TTY=$(tty)
  export GPG_TTY
fi

# Upkeep: update everything, then clean up. It asks nothing and never restarts. On Arch the old package files stay, so you can go back.
# An alias of that name from an older version would break the function.
unalias aup 2>/dev/null
aup() {
  local tool='' orphans='' failed=''
  local -a root=() apt=()
  [ "$(id -u)" -eq 0 ] || root=(sudo)
  apt=("${root[@]}" env DEBIAN_FRONTEND=noninteractive apt -y -o 'Dpkg::Options::=--force-confdef' -o 'Dpkg::Options::=--force-confold')
  for tool in apt dnf pacman brew none; do
    command -v "$tool" >/dev/null 2>&1 && break
  done
  [ "$tool" = none ] || echo ">>> Updating the packages with '$tool'"
  case $tool in
    apt) "${apt[@]}" update && "${apt[@]}" full-upgrade ;;
    dnf) "${root[@]}" dnf upgrade --refresh -y ;;
    pacman) "${root[@]}" pacman -Syu --noconfirm ;;
    brew) brew update && env HOMEBREW_NO_ASK=1 brew upgrade ;;
    *) echo "No apt, dnf, pacman or brew found." >&2; false ;;
  esac || failed=", 'package update'"
  if [ -z "$failed" ]; then
    echo ">>> Cleaning up"
    case $tool in
      apt) "${apt[@]}" autoremove ;;
      dnf) "${root[@]}" dnf autoremove -y ;;
      pacman) orphans=$(pacman -Qdtq); [ -z "$orphans" ] || echo "$orphans" | xargs "${root[@]}" pacman -Rs --noconfirm ;;
      brew) brew autoremove ;;
    esac || failed="$failed, 'unused packages'"
    case $tool in
      apt) "${apt[@]}" autoclean ;;
      dnf) "${root[@]}" dnf clean packages ;;
      brew) brew cleanup ;;
    esac || failed="$failed, 'old package files'"
  fi
  if command -v snap >/dev/null 2>&1; then
    echo ">>> Updating the snap apps"
    "${root[@]}" snap refresh || failed="$failed, 'snap'"
  fi
  if command -v flatpak >/dev/null 2>&1; then
    echo ">>> Updating the flatpak apps"
    { flatpak update -y --noninteractive && flatpak uninstall --unused -y --noninteractive; } || failed="$failed, 'flatpak'"
  fi
  # On Arch, a new kernel removes the files of the running one.
  if [ -f /var/run/reboot-required ] || { [ "$tool" = pacman ] && [ -d /usr/lib/modules ] && [ ! -d "/usr/lib/modules/$(uname -r)" ]; } || { [ "$tool" = dnf ] && "${root[@]}" env LC_ALL=C dnf -y needs-restarting -r 2>/dev/null | grep -q 'Reboot is required'; }; then
    echo ">>> A restart is needed"
  fi
  [ -z "$failed" ] || { echo ">>> Failed: ${failed#, }" >&2; return 1; }
  echo ">>> Done"
}

# Aliases
alias clear-hist='cat /dev/null > ~/.bash_history && history -c && echo "Shell history cleared."'
alias login-summary='LOGIN_SUMMARY_FORCE=1 sh /etc/ssh/sshrc'
alias ssh-review='review_log SSH "failed|invalid|refused" /dev/null -u ssh -u sshd'
alias fail2ban-review='review_log Fail2Ban "\] (un)?ban " /var/log/fail2ban.log -u fail2ban'
alias ufw-review='review_log UFW "ufw.*(block|deny|reject)" /dev/null -k'
alias upgrade-review='review_log "automatic update" "(^|[^a-z0-9-])(errors?|warnings?|critical|failed)([^a-z0-9-]|\$)" /var/log/unattended-upgrades/unattended-upgrades.log -u apt-daily-upgrade -u dnf-automatic -u dnf5-automatic -u auto-updates'

# Usage: review_log NAME PATTERN LOG_FILE JOURNALCTL_OPTIONS... Shows the lines of the last 24 hours that match, from the journal, and
# from LOG_FILE and the file before it when they exist. Fail2Ban and unattended-upgrades write to files of their own.
review_log() {
  local name=$1 pattern=$2 file=$3 since lines more part
  shift 3
  since=$(date -d '24 hours ago' '+%Y-%m-%d %H:%M:%S')
  lines=$(sudo journalctl "$@" --since '24 hours ago' --no-pager) || { echo "Could not read the $name log." >&2; return 1; }
  for part in "$file.1" "$file"; do
    sudo test -f "$part" || continue
    more=$(sudo awk -v since="$since" '/^[0-9]/ && $0 >= since' "$part") || { echo "Could not read '$part'." >&2; return 1; }
    lines="$lines"$'\n'"$more"
  done
  printf '%s\n' "$lines" | grep -Ei "$pattern" || echo "No $name review entries found."
}

# Loaded message. Shown once, right before the first prompt, then it removes itself.
if [[ $- == *i* ]]; then
  show_load_time() {
    local code=$? now=${EPOCHREALTIME//[^0-9]/} color=32 ms i
    if [ -n "$load_start" ] && [ -n "$now" ]; then
      ms=$(( (now - load_start) / 1000 ))
      [ "$ms" -ge 500 ] && color=33
      [ "$ms" -ge 1500 ] && color=31
      printf '>>> .bashrc loaded in \033[1;%sm%s ms\033[0m\n' "$color" "$ms"
    else
      echo ">>> .bashrc loaded"
    fi
    PROMPT_COMMAND=${PROMPT_COMMAND//show_load_time; /}
    for i in "${!PROMPT_COMMAND[@]}"; do
      [ "$i" = 0 ] || PROMPT_COMMAND[i]=${PROMPT_COMMAND[i]//show_load_time; /}
    done
    unset load_start
    unset -f show_load_time
    return "$code"
  }
  PROMPT_COMMAND="show_load_time; $PROMPT_COMMAND"
fi

# fus: .bashrc settings - end
