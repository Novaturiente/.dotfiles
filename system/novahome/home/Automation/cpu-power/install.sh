#!/usr/bin/env bash
# Install cpu-power: lift the Acer 20 W cap (DTT UUID), PL1 35 W on AC, 28 W when hot or on battery.
# Replaces thermald (both write PL1; thermald's 54 C SEN3 trip saws PL1 between 12 and 28 W).
# Script is copied to /usr/local/bin so a root service never runs a user-writable file.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
here="$(dirname "$(readlink -f "$0")")"

systemctl disable --now thermald.service 2>/dev/null || true
install -m 755 -o root -g root "$here/cpu-power.sh" /usr/local/bin/cpu-power

cat > /etc/systemd/system/cpu-power.service <<'CONF'
[Unit]
Description=Lift Acer 20 W CPU cap; PL1 35 W on AC, 28 W when hot or on battery
Conflicts=thermald.service

[Service]
ExecStart=/usr/local/bin/cpu-power
# Always return to the firmware default 28 W when the service stops or crashes
ExecStopPost=/bin/sh -c 'for z in /sys/class/powercap/intel-rapl:0 /sys/class/powercap/intel-rapl-mmio:0; do echo 28000000 > $z/constraint_0_power_limit_uw; done'
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
CONF
systemctl daemon-reload
systemctl enable --now cpu-power.service
systemctl restart cpu-power.service
sleep 1
systemctl --no-pager status cpu-power.service | head -8
