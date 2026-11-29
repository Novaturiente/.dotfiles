#!/usr/bin/env bash
# Prevent iwlwifi firmware crashes (-110 RT ucode) on this 24/7 server.
# Root cause: wifi power saving + sustained traffic wedges the AX211 card.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }

# 1. NetworkManager: never enable wifi power saving (2 = disable)
mkdir -p /etc/NetworkManager/conf.d
cat > /etc/NetworkManager/conf.d/wifi-powersave.conf <<'CONF'
[connection]
wifi.powersave = 2
CONF

# 2. Driver-level: no power save, always-on power scheme
cat > /etc/modprobe.d/iwlwifi-server.conf <<'CONF'
options iwlwifi power_save=0
options iwlmvm power_scheme=1
CONF

# 3. Apply to the running interface immediately (no reboot needed)
iw dev wlan0 set power_save off || true

# 4. This is a server: never sleep, ignore lid
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
mkdir -p /etc/systemd/logind.conf.d
cat > /etc/systemd/logind.conf.d/server-lid.conf <<'CONF'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
CONF
systemctl restart systemd-logind

echo "Done. Verify: iw dev wlan0 get power_save  ->  should say off"
