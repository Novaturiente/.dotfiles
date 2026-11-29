#!/bin/sh
# tab-roots.sh: sets window option @root, shown before the tab number, to the window's
# project: git repo (main checkout name, so worktrees map back) of its active real pane,
# else that folder's name. Only the lowest-numbered tab of a session per project gets
# it; the others are unset. Run by state.sh save (cd, window create/close/rename).
tab=$(printf '\t')
seen=''
# One line per window: active real pane wins, else its first real pane (not a sidebar or slot).
# -f: skip overview.sh's _ov* sessions, which list every pane a second time.
tmux list-panes -a -f '#{!=:#{m:_ov*,#{session_name}},1}' -F "#{session_id}$tab#{window_index}$tab#{window_id}$tab#{?#{||:#{@sidebar},#{@slot}},1,0}$tab#{pane_active}$tab#{pane_current_path}" |
	awk -F"$tab" -v OFS="$tab" '$4 == 0 && (!($3 in p) || $5 == 1) { p[$3] = $6; k[$3] = $1 OFS $2 }
		END { for (w in p) print k[w], w, p[w] }' |
	sort -t"$tab" -k1,1 -k2,2n |
	while IFS="$tab" read -r s _ w path; do
		if r=$(git -C "$path" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
			name=$(basename "$(dirname "$r")")
		else
			name=$(basename "$path")
		fi
		case $seen in *"$tab$s/$name$tab"*) tmux set -w -t "$w" -u @root ;; *)
			seen="$seen$tab$s/$name$tab"
			tmux set -w -t "$w" @root "$name"
			;;
		esac
	done
