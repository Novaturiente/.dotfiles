# Editor and system update aliases
# alias vi="nvim"
alias vi="nvim"
# no sudo: novarch refuses root and calls sudo itself
alias inova="novarch sync"
alias unova="novarch upgrade"
alias anova="novarch add"
alias rnova="novarch remove"

alias cedit="nvim -c 'enew | put + | setlocal buftype=nofile bufhidden=wipe noswapfile'"

# Plain `tmux`: attach to the last session if a server runs, else start one.
# Inside tmux: session picker instead of nesting. With args: unchanged.
tmux() {
    if (( $# )); then command tmux "$@"
    elif [[ -n $TMUX ]]; then command tmux choose-session
    else
        # Most recent session except "scratch" (prefix+t popup, status bar off).
        local s=$(command tmux ls -F '#{session_last_attached} #{session_name}' 2>/dev/null |
            grep -v ' scratch$' | sort -rn | head -1 | cut -d' ' -f2-)
        if [[ -n $s ]]; then command tmux attach -t "=$s"; else command tmux new-session; fi
    fi
}
# Inside tmux: every cd saves tmux state, so a restore reopens panes in their last folder.
[[ -n $TMUX ]] && chpwd_functions+=(_tmux_state_save)
_tmux_state_save() { ~/.config/tmux/state.sh save 2>/dev/null; }
# tmux on novahome (like herdr --remote). Run from a plain Ghostty window.
# Bare `tmux` there runs the fish wrapper: starts tmux.service if needed, then attaches.
alias th="ssh -t novahome tmux"

# Claude project: lazygit (30%) + novacode (70%)
# in a persistent tmux session named after the target dir (default: $PWD).
# Inside tmux -> switch-client; outside tmux -> start tmux and attach.
cproj() {
    local dir="${1:-$PWD}"
    dir="${dir:A}"
    [[ -d "$dir" ]] || { echo "cproj: not a directory: $dir" >&2; return 1; }

    local session
    session="$(basename "$dir")"
    session="${session#.}"
    session="${session//:/-}"
    session="${session//./-}"
    session="${session// /_}"

    export PATH="$HOME/.local/bin:${CARGO_HOME:-$HOME/.local/share/cargo}/bin:$HOME/.npm-global/bin:${GOPATH:-$HOME/go}/bin:$PATH"
    tmux set-environment -g PATH "$PATH" 2>/dev/null || true

    local lazygit_bin claude_cmd
    lazygit_bin="$(command -v lazygit || echo /usr/bin/lazygit)"
    claude_cmd="$(command -v novacode || echo novacode)"

    local needs_rebuild=1
    if tmux has-session -t="$session" 2>/dev/null; then
        if [[ "$(tmux list-panes -t "$session" 2>/dev/null | wc -l)" -ge 2 ]]; then
            needs_rebuild=0
        else
            tmux kill-session -t "$session" 2>/dev/null
        fi
    fi

    if [[ "$needs_rebuild" -eq 1 ]]; then
        tmux new-session -d -s "$session" -x 200 -y 50 -c "$dir" "CPROJ=1 $lazygit_bin"
        tmux split-window -h -l 70% -t "$session" -c "$dir" "CPROJ=1 $claude_cmd"
        tmux select-pane -t "$session" -R
    fi

    # Remember the project dir on the session.
    tmux set-option -t "$session" @cproj_dir "$dir" 2>/dev/null || true

    # Focus the claude pane (rightmost) regardless of rebuild/reuse
    local claude_pane
    claude_pane="$(tmux list-panes -t "$session" -F '#{pane_id} #{pane_left}' \
        | sort -k2 -n | tail -1 | cut -d' ' -f1)"
    [[ -n "$claude_pane" ]] && tmux select-pane -t "$claude_pane"

    if [[ -n "$TMUX" ]]; then
        tmux switch-client -t "$session"
    else
        tmux attach-session -t "$session"
    fi
}

# ---- ls Aliases (with eza) ----
alias la='eza -al --color=always --group-directories-first --icons=always "$@"'
alias ls='eza -a --color=always --group-directories-first --icons=always "$@"'
alias ll='eza -l --color=always --group-directories-first --icons=always "$@"'
alias lt='eza -aT --color=always --group-directories-first --icons=always "$@"'
alias l.="eza -a | grep -e '^\.'"

alias rm="trash"

# function, not alias: an alias expands to rsync before Tab, so rsync's host/remote completer ran instead of plain cp path completion
unalias cp 2>/dev/null
cp() { rsync -ah --info=progress2 --inplace --no-whole-file "$@" }

alias jctl="journalctl -p 3 -xb"
alias tarnow='tar -acf '
alias untar='tar -zxvf '
alias wget='wget -c '
alias dir='dir --color=auto'
alias vdir='vdir --color=auto'
# alias grep='rg --color=auto'
alias fgrep='fgrep --color=auto'
alias egrep='egrep --color=auto'
alias cat='bat --paging=never'

alias gadd='git add . && git commit -m "Update"'
alias hotspot='nmcli dev wifi hotspot ifname wlp0s20f3 ssid Novapc password "$HOTSPOT_PASSWORD"'
alias fileserver="python3 -m http.server 8080 --directory ~/Share"

alias winstart="docker compose -f ~/.config/winapps/compose.yaml start"
alias winstop="docker compose -f ~/.config/winapps/compose.yaml stop"
alias winrestart="ssh nova@novahome docker restart windows"
alias winsopen="ssh nova@novahome docker start windows && winapps windows"

alias editsystem="nvim ~/.dotfiles/system/packages"
alias systemupdate="sudo reflector --latest 10 --protocol https --sort rate --save /etc/pacman.d/mirrorlist && paru -Syu"


alias eeclogin="ssh -i ~/.ssh/id_eecdev eecdev@$EEC_SERVER_IP"

# Alias, not a symlink: the process stays named novacode for the tmux sidebar.
alias nv="novacode"

alias lsql="lazysql"
