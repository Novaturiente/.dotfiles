#!/usr/bin/env bash
# Revert what set-public-dns.sh did: clear the static DNS override on a
# NetworkManager connection so DHCP-provided DNS (e.g. router-pushed Pi-hole)
# takes effect again.
#
# Usage:
#   sudo ./unset-public-dns.sh                 # uses default connection name below
#   sudo CONNECTION=MyWifi ./unset-public-dns.sh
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

echo ">> Clearing IPv4 DNS override on '$CONNECTION'"
nmcli connection modify "$CONNECTION" \
  ipv4.dns "" \
  ipv4.ignore-auto-dns no

echo ">> Clearing IPv6 DNS override on '$CONNECTION'"
nmcli connection modify "$CONNECTION" \
  ipv6.dns "" \
  ipv6.ignore-auto-dns no

echo ">> Reactivating connection (brief network blip)"
nmcli connection up "$CONNECTION" >/dev/null

echo ">> Flushing resolver cache"
resolvectl flush-caches

echo
echo ">> Active DNS servers per link:"
resolvectl status | grep -E "^Link|DNS Servers" | grep -v "^$"

echo
echo "Done. The connection will now use whatever DNS the router/DHCP pushes."
echo "Test with:  dig +short ads.youtube.com   (should be 0.0.0.0 if router points at Pi-hole)"
