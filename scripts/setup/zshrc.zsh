# <--Febkosq8 .zshrc - start-->

# Locale. Category overrides are cleared so a missing one does not break tools such as manpath.
if locale -a 2>/dev/null | grep -qi '^en_US.utf-\?8$'; then
  export LANG="en_US.UTF-8"
else
  export LANG="C.UTF-8"
fi
unset LANGUAGE LC_ALL LC_CTYPE LC_NUMERIC LC_TIME LC_COLLATE LC_MONETARY LC_MESSAGES LC_PAPER LC_NAME LC_ADDRESS LC_TELEPHONE LC_MEASUREMENT LC_IDENTIFICATION

# Command history
HISTFILE="$HOME/.zsh_history"
HISTSIZE=5000
SAVEHIST=10000
setopt HIST_IGNORE_ALL_DUPS HIST_IGNORE_SPACE HIST_SAVE_NO_DUPS SHARE_HISTORY EXTENDED_HISTORY

# Editor
export EDITOR=vim
export VISUAL=vim
export SYSTEMD_EDITOR=vim

# Completion
autoload -Uz compinit
zmodload zsh/complist 2>/dev/null
compinit
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'

# Plugins. Their folder depends on the Linux system.
for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  for folder in /usr/share /usr/share/zsh/plugins; do
    if [ -f "$folder/$plugin/$plugin.zsh" ]; then
      . "$folder/$plugin/$plugin.zsh"
      break
    fi
  done
done
unset plugin folder

# Prompt
PROMPT='%F{blue}┌──%f%F{cyan}(%f%F{208}%n@%m%f%F{cyan})%f-%F{cyan}[%f%F{green}%~%f%F{cyan}]%f
%F{blue}└─%f%F{red}$%f '

# Update everything
if command -v apt >/dev/null 2>&1; then
  alias aup='sudo apt update && sudo apt full-upgrade -y && sudo apt autoremove -y'
elif command -v dnf >/dev/null 2>&1; then
  alias aup='sudo dnf upgrade --refresh -y && sudo dnf autoremove -y'
elif command -v pacman >/dev/null 2>&1; then
  alias aup='sudo pacman -Syu'
fi

# Aliases
alias clearhist='cat /dev/null > ~/.zsh_history && fc -p ~/.zsh_history && echo "Shell history cleared."'
alias loginsummary='LOGIN_SUMMARY_FORCE=1 sh /etc/ssh/sshrc'
alias sshreview='sudo journalctl -u ssh -u sshd --since "24 hours ago" --no-pager | grep -Ei "failed|invalid|refused" || echo "No SSH review entries found."'
alias fail2banreview='sudo journalctl -u fail2ban --since "24 hours ago" --no-pager | grep -Ei "ban|unban" || echo "No Fail2Ban review entries found."'
alias ufwreview='sudo journalctl -k --since "24 hours ago" --no-pager | grep -Ei "ufw.*(block|deny|reject)" || echo "No UFW review entries found."'
alias upgradereview='sudo journalctl -u unattended-upgrades --since "24 hours ago" --no-pager | grep -Ei "error|warning|failed" || echo "No unattended-upgrades review entries found."'

echo ">>> .zshrc loaded"

# <--Febkosq8 .zshrc - end-->
