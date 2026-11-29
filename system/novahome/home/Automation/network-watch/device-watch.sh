#!/bin/bash
# Wi-Fi stranger watch. Run by device-watch.timer every 5 minutes.
# 1) ping-sweep the DHCP range so this host's neighbour table can resolve client IPs
# 2) poll the router (router-clients.sh) -> MAC BAND RATE RSSI IP
# 3) hand the table to device-watch.py, which decides and alerts (see NOTES.md)
# Test overrides: CLIENTS_FILE (fixture instead of router), SELF_MAC, STATE_DIR,
# DRY_RUN=1, DRY_RUN_STATE=1, NO_SWEEP=1.
set -uo pipefail
export PATH="/usr/sbin:/usr/bin:/bin:/usr/local/bin:$PATH"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG="${STATE_DIR:-$DIR}/device-watch.log"
mkdir -p "${STATE_DIR:-$DIR}"

if [ -n "${CLIENTS_FILE:-}" ]; then
  clients=$(cat "$CLIENTS_FILE")
else
  if [ -z "${NO_SWEEP:-}" ]; then
    seq 33 254 | xargs -P 64 -I{} ping -c1 -W1 192.168.220.{} >/dev/null 2>&1
  fi
  clients=$("$DIR/router-clients.sh" 2>>"$LOG")
fi

printf '%s\n' "$clients" | python3 "$DIR/device-watch.py"
