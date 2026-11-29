# cpu-power

## Index summary
Root system service `cpu-power.service` lifts the Acer EC's hidden 20 W CPU cap and runs the i5-1240P long-term power limit (PL1) at 35 W on AC, 28 W when hot or on battery. **Replaces `thermald`** (disabled; `Conflicts=thermald.service`): never run both, and never add another PL1 writer.

## Why (found 2026-11-21/22)
- Under load the package sat at exactly 20.00 W (~1.5 GHz all-core) with PL1/PL2 35/64 W unlocked, PL3 off, cTDP nominal, 61 °C. No OS-visible register explained it.
- Cause: the Acer A515-57G EC falls back to a 20 W cap while no Intel DTT policy is selected (`/sys/bus/platform/devices/INTC1041:00/uuids/current_uuid` = `INVALID`, the default on Linux).
- `thermald --adaptive` lifts it (it selects a policy) but applies Acer's `HH5A4_Normal_U28` table: PL1 max 28 W and a passive trip at 54 °C on the EC board sensor `SEN3`, which sawed PL1 between 12 W and 28 W (1.0-2.4 GHz) on this box.
- Writing UUID `42A441D6-AE6A-462b-A84B-4A8CE79027D3` to `current_uuid` alone, without thermald, lifted the cap: steady 28.00 W, ~2.1 GHz all-core, pkg 72 °C (test 2026-11-22, `~/Data/uuid-test.sh`).
- 35 W in Acer's own tables exists only in their Performance mode (set by Acer's Windows app, no Linux switch); this service sets it directly.

## How it works
- `cpu-power.sh` every 5 s: re-writes the UUID if it is not set, reads `x86_pkg_temp`, `SEN3` and `ACAD/online`.
- AC, pkg ≤ 80 °C and SEN3 ≤ 56 °C → 35 W. Pkg ≥ 90 °C, SEN3 ≥ 60 °C or battery → 28 W. SEN3 limits chosen 2026-11-22 to stay near Acer's 54 °C trip (SEN3 location on the board unknown; battery heat is the concern). In between the current limit stays (hysteresis).
- Writes `constraint_0_power_limit_uw` on both `intel-rapl:0` (MSR) and `intel-rapl-mmio:0` (MMIO); the CPU uses the lower one.
- CPU still self-throttles at 92 °C (TjMax 100 minus TCC offset 8). `ExecStopPost` writes 28 W back.
- Logs: `journalctl -u cpu-power`. Logic self-check: `cpu-power/cpu-power.sh --test`.
- Check under load: `sudo turbostat --quiet --show Busy%,Bzy_MHz,PkgWatt,PkgTmp --interval 5 --num_iterations 3`.

## Install / update
`sudo ~/Automation/cpu-power/install.sh` disables thermald, copies the script to `/usr/local/bin/cpu-power` and (re)starts the service. Re-run after editing `cpu-power.sh`.

## Undo (back to thermald)
`sudo systemctl disable --now cpu-power.service && sudo rm /etc/systemd/system/cpu-power.service /usr/local/bin/cpu-power && sudo systemctl enable --now thermald`
