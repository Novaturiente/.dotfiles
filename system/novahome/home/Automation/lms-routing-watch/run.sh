#!/usr/bin/env bash
# Timer entry: runs watch.sh, alerts Gotify after 2 failing runs in a row and once on recovery.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
eval "$(grep -E '^COOLIFY_(URL|API_KEY)=' "$HOME/.env" | sed 's/^/export /')"
eval "$(grep -E '^GOTIFY_(URL|APP_TOKEN)=' "$HOME/Automation/docker-auto-update/.env" | sed 's/^/export /')"
STATE="$DIR/state"   # consecutive failing runs
LOG="$DIR/watch.log"

notify() { # notify <title> <message> <priority>
  curl -fsS -m 15 "${GOTIFY_URL:-http://localhost:8088}/message?token=${GOTIFY_APP_TOKEN:-}" \
    -F "title=$1" -F "message=$2" -F "priority=$3" >/dev/null || echo "gotify post failed" >>"$LOG"
}

out=$(flock -n /tmp/lms-routing-watch.lock timeout 300 "$DIR/watch.sh" 2>&1)
rc=$?
[ $rc -eq 1 ] && [ -z "$out" ] && exit 0 # flock busy: another run is going
fails=$(cat "$STATE" 2>/dev/null || echo 0)
echo "$(date -Iseconds) rc=$rc $(printf '%s' "$out" | head -1)" >>"$LOG"
tail -n 2000 "$LOG" >"$LOG.tmp" && mv "$LOG.tmp" "$LOG"

if [ $rc -eq 0 ]; then
  [ "$fails" -ge 2 ] && notify "LMS routing OK again" "All LMS paths on learning.eecglobal.com are served by the LMS." 5
  echo 0 >"$STATE"
else
  fails=$((fails + 1)); echo "$fails" >"$STATE"
  [ "$fails" -eq 2 ] && notify "LMS routing broken" "$out" 8
fi
exit 0
