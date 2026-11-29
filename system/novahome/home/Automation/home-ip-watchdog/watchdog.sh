#!/usr/bin/env bash
# Detects the home public IP, and if it differs from the last-known value,
# updates the OCI security list and the VPS iptables HOME_DNS chain.
# Triggered by home-ip-watchdog.timer every 5 minutes.
set -euo pipefail

STATE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/home-ip-watchdog"
STATE_FILE="$STATE_DIR/last-ip"
mkdir -p "$STATE_DIR"

log() { printf '[%s] %s\n' "$(date -Iseconds)" "$*"; }

# shellcheck source=/dev/null
source "$HOME/.oci/tg-vpn-resources.env"

# Detect the *home* uplink interface — the default route NOT via Tailscale/WireGuard.
# Critical when this host has a Tailscale exit node set: without binding to the
# physical NIC, IP-echo services see the exit node's IP and the watchdog would
# happily replace the OCI rule with the Tailscale exit's public IP, locking out
# every other home device.
HOME_IFACE=$(ip -4 route show default | awk '$5 !~ /^(tailscale|wg|mullvad)/ {print $5; exit}')
if [[ -z "$HOME_IFACE" ]]; then
    log "ERROR: cannot determine home uplink interface (no non-tunnel default route)"
    exit 1
fi

IP1=$(curl -s -4 --interface "$HOME_IFACE" --max-time 10 https://api.ipify.org || true)
IP2=$(curl -s -4 --interface "$HOME_IFACE" --max-time 10 https://ifconfig.me || true)

if [[ -z "$IP1" || -z "$IP2" ]]; then
    log "ERROR: IP detection failed (ipify='$IP1', ifconfig.me='$IP2')"
    exit 1
fi

if [[ "$IP1" != "$IP2" ]]; then
    log "WARN: echo services disagree (ipify=$IP1, ifconfig.me=$IP2); skipping"
    exit 1
fi

CURRENT_IP="$IP1"
if ! [[ "$CURRENT_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    log "ERROR: invalid IP format '$CURRENT_IP'"
    exit 1
fi

LAST_IP=""
[[ -f "$STATE_FILE" ]] && LAST_IP=$(<"$STATE_FILE")

if [[ "$CURRENT_IP" == "$LAST_IP" ]]; then
    exit 0
fi

log "IP changed: ${LAST_IP:-<none>} -> $CURRENT_IP, syncing OCI + VPS"

if ! oci network security-list update --security-list-id "$SL_ID" --force --wait-for-state AVAILABLE \
    --ingress-security-rules "[
        {\"protocol\":\"6\",\"source\":\"0.0.0.0/0\",\"sourceType\":\"CIDR_BLOCK\",\"isStateless\":false,\"tcpOptions\":{\"destinationPortRange\":{\"min\":22,\"max\":22}}},
        {\"protocol\":\"17\",\"source\":\"$CURRENT_IP/32\",\"sourceType\":\"CIDR_BLOCK\",\"isStateless\":false,\"udpOptions\":{\"destinationPortRange\":{\"min\":53,\"max\":53}}},
        {\"protocol\":\"6\",\"source\":\"$CURRENT_IP/32\",\"sourceType\":\"CIDR_BLOCK\",\"isStateless\":false,\"tcpOptions\":{\"destinationPortRange\":{\"min\":53,\"max\":53}}},
        {\"protocol\":\"6\",\"source\":\"$CURRENT_IP/32\",\"sourceType\":\"CIDR_BLOCK\",\"isStateless\":false,\"tcpOptions\":{\"destinationPortRange\":{\"min\":80,\"max\":80}}}
    ]" >/dev/null; then
    log "ERROR: OCI security list update failed"
    exit 1
fi
log "OCI security list updated"

if ! ssh -o BatchMode=yes -o ConnectTimeout=15 "ubuntu@$PUBLIC_IP" "
    sudo iptables -F HOME_DNS &&
    sudo iptables -A HOME_DNS -p udp -s $CURRENT_IP/32 --dport 53 -j ACCEPT &&
    sudo iptables -A HOME_DNS -p tcp -s $CURRENT_IP/32 --dport 53 -j ACCEPT &&
    sudo iptables -A HOME_DNS -p tcp -s $CURRENT_IP/32 --dport 80 -j ACCEPT &&
    sudo netfilter-persistent save
" >/dev/null 2>&1; then
    log "ERROR: VPS iptables update failed; state NOT saved, will retry next run"
    exit 1
fi
log "VPS iptables updated"

printf '%s\n' "$CURRENT_IP" > "$STATE_FILE"
log "Done."
