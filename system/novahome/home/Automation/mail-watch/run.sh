#!/usr/bin/env bash
# Health check for the Stalwart mail server at mail.eecglobal.com.
# Gotify alert after 2 failed runs in a row, and once more when it recovers.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE="$DIR/state"            # number of consecutive failed runs
LOG="$DIR/watch.log"
HOST=mail.eecglobal.com
ST="$HOME/.novacode/skills/stalwart/stalwart.sh"
eval "$(grep -E '^GOTIFY_(URL|APP_TOKEN)=' "$HOME/Automation/docker-auto-update/.env" | sed 's/^/export /')"

problems=()

code=$(curl -s -m 15 -o /dev/null -w '%{http_code}' "https://$HOST/healthz/live")
[ "$code" = 200 ] || problems+=("web/JMAP /healthz/live returned HTTP $code")

# Test the greeting text, not the pipe status: head -1 SIGPIPEs openssl, which pipefail counts as failure.
greeting() { (echo "$2"; sleep 3) | timeout 15 openssl s_client -connect "$HOST:$1" -quiet 2>/dev/null | head -1; }
[[ $(greeting 993 'a LOGOUT') == '* OK'* ]] || problems+=("IMAPS 993 gave no greeting")
[[ $(greeting 465 QUIT) == 220* ]] || problems+=("SMTPS 465 gave no greeting")

# The 2026-11-20 outage: "Too many open files" errors, then the server stopped working.
recent=$("$ST" GET '/logs?limit=1&filter=Too%20many%20open%20files' 2>/dev/null | python3 -c '
import json, sys, datetime as dt
items = json.load(sys.stdin)["data"]["items"]
if items:
    t = dt.datetime.fromisoformat(items[0]["timestamp"].replace("Z", "+00:00"))
    if dt.datetime.now(dt.timezone.utc) - t < dt.timedelta(minutes=15):
        print(items[0]["timestamp"])
') || problems+=("management API unreachable")
[ -n "${recent:-}" ] && problems+=("'Too many open files' logged at $recent UTC")

# Mail retried 8+ times (several hours) means delivery is stuck.
stuck=$("$ST" queue 2>/dev/null | grep -c 'retries=\([89]\|[1-9][0-9]\)')
[ "${stuck:-0}" -gt 0 ] && problems+=("$stuck queued message(s) retried 8+ times (run: stalwart.sh queue)")

fails=$(cat "$STATE" 2>/dev/null || echo 0)
gotify() {
  curl -s -m 15 -o /dev/null "${GOTIFY_URL:-http://localhost:8088}/message?token=$GOTIFY_APP_TOKEN" \
    -F "title=$1" -F "message=$2" -F "priority=$3"
}

if [ ${#problems[@]} -eq 0 ]; then
  [ "$fails" -ge 2 ] && gotify "Mail server recovered" "$HOST passes all checks again." 5
  echo 0 > "$STATE"; rm -f "$DIR/alerted"
else
  fails=$((fails + 1)); echo "$fails" > "$STATE"
  msg=$(printf '• %s\n' "${problems[@]}")
  echo "$(date '+%F %T') fail#$fails $msg" | tr '\n' ' ' >> "$LOG"; echo >> "$LOG"
  # Alert from the 2nd failed run, and again whenever the problem list changes.
  if [ "$fails" -ge 2 ] && [ "$msg" != "$(cat "$DIR/alerted" 2>/dev/null)" ]; then
    gotify "Mail server problem: $HOST" "$msg" 8
    printf '%s' "$msg" > "$DIR/alerted"
  fi
fi
exit 0
