#!/usr/bin/env bash
# Override a NetworkManager Wi-Fi/Ethernet connection's DNS with Cloudflare + Google,
# discarding whatever DHCP hands out. Persists across reboots.
#
# Usage:
#   sudo ./set-public-dns.sh                 # uses default connection name below
#   sudo CONNECTION=MyWifi ./set-public-dns.sh
set -euo pipefail

CONNECTION="${CONNECTION:-Deathstar}"

if [[ $EUID -ne 0 ]]; then
  echo "Must be run as root (use sudo)." >&2
  exit 1
fi

if ! nmcli -t -f NAME connection show | grep -Fxq "$CONNECTION"; then
  echo "Connection '$CONNECTION' not found. Available connections:" >&2
  nmcli -t -f NAME,TYPE connection show >&2
  exit 1
fi

echo ">> Setting IPv4 DNS on '$CONNECTION' to 1.1.1.1, 8.8.8.8"
nmcli connection modify "$CONNECTION" \
  ipv4.dns "1.1.1.1 8.8.8.8" \
  ipv4.ignore-auto-dns yes

echo ">> Setting IPv6 DNS on '$CONNECTION' to Cloudflare + Google"
nmcli connection modify "$CONNECTION" \
  ipv6.dns "2606:4700:4700::1111 2001:4860:4860::8888" \
  ipv6.ignore-auto-dns yes

echo ">> Reactivating connection (brief network blip)"
nmcli connection up "$CONNECTION" >/dev/null

echo ">> Flushing resolver cache"
resolvectl flush-caches

echo
echo ">> Active DNS servers per link:"
resolvectl status | grep -E "^Link|DNS Servers" | grep -v "^$"

echo
echo "Done. Test with:  dig +short api.telegram.org"
