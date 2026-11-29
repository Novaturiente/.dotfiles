#!/bin/bash
# prefix+w: Hyprland-style overview. A temporary session "_overview" holds one tiled pane per tab
# (window) of every session; each pane runs a nested tmux client on a hidden grouped session
# "_ov_N" showing that tab, so every tile is the real tab: live and fully interactive.
# Click a tile or move with Ctrl+h/j/k/l, then prefix+w again: jump to that tab and tear the overview down.
#   overview.sh toggle <client> <client_session> <window> -> prefix+w (nova/.tmux.conf); the
#                                                   tile of <window> (the current tab) starts focused.
#   overview.sh gc                               -> client-session-changed hook: overview left
#                                                   another way (j/k, sidebar) -> tear it down.
# Sessions named _ov* are skipped by state.sh, agent-sidebar.sh and agent-notes.sh (list -f filters).
# While open, each real tab is sized to its tile (window-size latest); it resizes back on exit.
ov=_overview
# Catppuccin Mocha, one colour per project in order of first appearance.
colours=(cba6f7 89b4fa a6e3a1 fab387 f5c2e7 94e2d5 f9e2af f38ba8 89dceb b4befe)

cleanup() {
	tmux kill-session -t "=$ov" 2>/dev/null
	tmux list-sessions -F '#{session_name}' | grep '^_ov_' | while read -r s; do tmux kill-session -t "=$s"; done
}

open() {
	cleanup
	read -r cw ch sock < <(tmux display -p -c "$1" '#{client_width} #{client_height} #{socket_path}')
	# Building: the nested clients attaching must not trigger gc.
	tmux set -g @ov_building 1
	declare -A ci=()
	rows=()
	# Pass 1: project per tab, like tab-roots.sh: git main-checkout name (worktrees map back), else
	# the folder name. ci = project's group number, in order of first appearance.
	while IFS=$'\t' read -r sid wid path wi wn; do
		if r=$(git -C "$path" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
			pj=$(basename "$(dirname "$r")")
		else
			pj=$(basename "$path")
		fi
		[ -n "${ci[$pj]}" ] || ci[$pj]=${#ci[@]}
		rows+=("${ci[$pj]}	${#rows[@]}	$sid	$wid	$pj	$wi	$wn")
	done < <(tmux list-windows -a -F '#{session_id}	#{window_id}	#{pane_current_path}	#{window_index}	#{window_name}' \
		-f '#{&&:#{!=:#{session_name},scratch},#{!=:#{m:_ov*,#{session_name}},1}}')
	# Pass 2: tiles grouped by project (tiled fills rows left to right), tab order kept inside a group.
	i=0 cur=
	while IFS=$'\t' read -r _ _ sid wid pj wi wn; do
		i=$((i + 1)) s=_ov_$i
		label="#[bg=#${colours[ci[$pj] % ${#colours[@]}]},fg=#11111b,bold] $pj #[nobold]▸ $wi: $wn #[default]"
		tmux new-session -d -t "$sid" -s "$s" \; set -t "$s" status off \; select-window -t "$s:$wid"
		cmd="env -u TMUX tmux -S '$sock' attach -t '=$s'"
		if [ $i = 1 ]; then
			# @mode regular in the same command list, so the session-created hook adds no sidebar.
			p=$(tmux new-session -d -P -F '#{pane_id}' -s "$ov" -n overview -x "$cw" -y "$((ch - 1))" "$cmd" \; \
				set -w -t "=$ov:" @mode regular \; set -w -t "=$ov:" pane-border-status top \; \
				set -w -t "=$ov:" pane-border-format ' #{@ov_label} ' \; \
				set -w -t "=$ov:" pane-border-lines heavy \; \
				set -w -t "=$ov:" pane-border-style fg=#45475a \; \
				set -w -t "=$ov:" pane-active-border-style fg=#ffffff)
		else
			# -t last tile: a new pane goes right after its target, so tiles keep the list order.
			p=$(tmux split-window -d -P -F '#{pane_id}' -t "$p" "$cmd") || break
			tmux select-layout -t "=$ov:" tiled
		fi
		tmux set -p -t "$p" @ov_target "$sid:$wid" \; set -p -t "$p" @ov_label "$label"
		[ "$wid" = "$2" ] && cur=$p
	done < <(printf '%s\n' "${rows[@]}" | sort -t$'\t' -n -k1,1 -k2,2)
	tmux select-layout -t "=$ov:" tiled \; switch-client -c "$1" -t "=$ov" \; set -gu @ov_building
	[ -n "$cur" ] && tmux select-pane -t "$cur"
}

case $1 in
toggle)
	if [ "$3" != "$ov" ]; then
		open "$2" "$4"
		exit
	fi
	t=$(tmux display -p -t "=$ov:" '#{@ov_target}')
	# Switch first: once the client is off _overview, killing it cannot move the client elsewhere.
	[ -n "$t" ] && tmux switch-client -c "$2" -t "${t%%:*}" \; select-window -t "$t"
	cleanup
	;;
gc)
	[ -z "$(tmux show -gqv @ov_building)" ] || exit 0
	tmux has-session -t "=$ov" 2>/dev/null || exit 0
	tmux list-clients -F '#{client_session}' | grep -qx "$ov" || cleanup
	;;
esac
