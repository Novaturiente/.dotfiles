#!/usr/bin/env bash
# Lift the Acer EC 20 W fallback cap and run PL1 35 W on AC, 28 W when hot or on battery.
# The EC holds the CPU at 20 W while no DTT policy UUID is selected; writing one lifts it (tested 2026-11-22).
# Hysteresis: hot when pkg >= 90 C or board sensor SEN3 >= 60 C; cool again when pkg <= 80 C and SEN3 <= 56 C.
set -euo pipefail

HIGH=35000000 LOW=28000000          # microwatts
PKG_HOT=90000 PKG_COOL=80000        # millidegrees C
SEN_HOT=60000 SEN_COOL=56000        # SEN3 = EC board sensor; Acer's own trip is 54 C
UUID=42A441D6-AE6A-462b-A84B-4A8CE79027D3

# pick <current_uw> <pkg_mC> <sen3_mC> <ac_online> -> prints the limit to use
pick() {
  local cur=$1 pkg=$2 sen=$3 ac=$4
  if [ "$ac" != 1 ] || [ "$pkg" -ge "$PKG_HOT" ] || [ "$sen" -ge "$SEN_HOT" ]; then echo "$LOW"
  elif [ "$pkg" -le "$PKG_COOL" ] && [ "$sen" -le "$SEN_COOL" ]; then echo "$HIGH"
  else echo "$cur"
  fi
}

if [ "${1:-}" = --test ]; then
  t() { [ "$(pick "$1" "$2" "$3" "$4")" = "$5" ] || { echo "FAIL pick $1 $2 $3 $4 != $5"; exit 1; }; }
  t "$LOW"  60000 50000 1 "$HIGH"   # cool on AC -> 35 W
  t "$HIGH" 92000 50000 1 "$LOW"    # package hot -> 28 W
  t "$HIGH" 70000 60000 1 "$LOW"    # board hot -> 28 W
  t "$LOW"  70000 58000 1 "$LOW"    # board between, stays low
  t "$LOW"  85000 50000 1 "$LOW"    # package between, stays low
  t "$HIGH" 85000 58000 1 "$HIGH"   # between, stays high
  t "$LOW"  70000 56000 1 "$HIGH"   # board cool again -> 35 W
  t "$HIGH" 50000 40000 0 "$LOW"    # battery -> 28 W
  echo "ok"; exit 0
fi

ZONES=(/sys/class/powercap/intel-rapl:0 /sys/class/powercap/intel-rapl-mmio:0)
zone() { grep -l "^$1\$" /sys/class/thermal/thermal_zone*/type | sed 's/type$/temp/'; }
PKG=$(zone x86_pkg_temp) SEN=$(zone SEN3)
AC=/sys/class/power_supply/ACAD/online
U=/sys/bus/platform/devices/INTC1041:00/uuids/current_uuid

set_limit() {
  for z in "${ZONES[@]}"; do echo "$1" > "$z/constraint_0_power_limit_uw"; done
  echo "PL1 -> $(( $1 / 1000000 )) W (pkg $(( $(cat "$PKG") / 1000 )) C, SEN3 $(( $(cat "$SEN") / 1000 )) C, AC $(cat "$AC"))"
}

cur=$LOW
set_limit "$cur"
while :; do
  # re-select the policy if anything (thermald exit, firmware) cleared it
  [ "$(cat "$U")" = "$UUID" ] || { echo "$UUID" > "$U"; echo "DTT policy UUID set"; }
  new=$(pick "$cur" "$(cat "$PKG")" "$(cat "$SEN")" "$(cat "$AC")")
  [ "$new" = "$cur" ] || { cur=$new; set_limit "$cur"; }
  sleep 5
done
