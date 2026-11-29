#!/usr/bin/env bash
# Pause/resume the reims-ctl macOS VM (tahoe) like the WinApps VM: freeze its QEMU scope,
# then push its RAM to swap. Usage: macos-vm.sh pause|resume
set -euo pipefail

unit=reims-ctl-tahoe.scope

case "${1:-}" in
  pause)
    systemctl --user freeze "$unit"
    cg=/sys/fs/cgroup$(systemctl --user show -P ControlGroup "$unit")
    # Reclaim no more than free swap minus 1 GiB: asking for more than swap can take makes
    # memory.reclaim retry for minutes (seen with swap 14.9/16 GiB full).
    swap_free=$(awk '/^SwapFree:/ {print $2 * 1024}' /proc/meminfo)
    want=$(( swap_free - (1 << 30) ))
    current=$(<"$cg/memory.current")
    (( want > current )) && want=$current
    if (( want > 0 )); then
      echo "$want" > "$cg/memory.reclaim" 2>/dev/null || true # EAGAIN when it falls short
    fi
    echo "paused; VM holds $(numfmt --to=iec <"$cg/memory.current") of RAM"
    ;;
  resume)
    systemctl --user thaw "$unit"
    echo resumed
    ;;
  *)
    echo "usage: ${0##*/} pause|resume" >&2
    exit 2
    ;;
esac
