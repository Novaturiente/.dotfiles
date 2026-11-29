#!/bin/sh
# Print the wireless clients currently associated with the Kerala Vision ONT.
# Output, tab separated: MAC  BAND  RATE_MBPS  RSSI_DBM  IP
# IP is filled in from this host's neighbour table and is empty for devices
# novahome has not exchanged traffic with recently.
set -eu

ROUTER=${ROUTER:-http://192.168.220.1}
DIR=$(dirname "$0")
PW=${ROUTER_PW:-$(cat "$DIR/.router-pw")}
JAR=$(mktemp); trap 'rm -f "$JAR"' EXIT

page=$(curl -s -c "$JAR" "$ROUTER/admin/login.asp")
tok=$(printf '%s' "$page" | grep -oE "csrftoken' value='[a-f0-9]{32}" | grep -oE '[a-f0-9]{32}')
code=$(printf '%s' "$page" | grep -oE "check_code'\)\.value='[^']+" | cut -d"'" -f3)
curl -s -b "$JAR" -c "$JAR" -o /dev/null -X POST "$ROUTER/boaform/admin/formLogin" \
  -d "username=root" -d "username1=root" -d "sec_lang=0" -d "loginSelinit=" -d "ismobile=" \
  --data-urlencode "psd=$PW" --data-urlencode "psd1=$PW" \
  --data-urlencode "verification_code=$code" -d "csrftoken=$tok"

ip neigh show | awk '$4=="lladdr"{print $5"\t"$1}' > "$JAR.arp"
{ cat /sys/class/net/wlan0/address; ip -4 -o addr show wlan0 | awk '{split($4,a,"/"); print a[1]}'; } | paste - - >> "$JAR.arp"

for idx in 0 1; do
  [ "$idx" = 0 ] && band=5GHz || band=2.4GHz
  # the client table always reports whichever radio was selected last
  curl -sL -b "$JAR" -c "$JAR" -o /dev/null \
    "$ROUTER/boaform/formWlanRedirect?redirect-url=/wlbasic.asp&wlan_idx=$idx"
  curl -s -b "$JAR" "$ROUTER/wlstatbl.asp" \
    | sed 's/<[^>]*>/|/g' | tr -s '|' '|' \
    | grep -oE '([0-9a-f]{2}:){5}[0-9a-f]{2}\|[0-9]+\|[0-9]+\|[0-9]+\|-[0-9]+' \
    | awk -F'|' -v b="$band" -v arp="$JAR.arp" '
        BEGIN { while ((getline line < arp) > 0) { split(line, a, "\t"); ip[a[1]] = a[2] } }
        { print $1 "\t" b "\t" $4 "\t" $5 "\t" ip[$1] }'
done
