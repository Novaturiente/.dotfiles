# home-ip-watchdog

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

`watchdog.sh` + systemd user timer, every 5 min: detects the home public IP (cross-checks `api.ipify.org` and `ifconfig.me`), and on change rewrites the OCI security-list ingress (TCP/UDP 53, TCP 80) via the OCI CLI, then flushes and repopulates the VPS `HOME_DNS` iptables chain over SSH. OCI first, iptables second; the state file `~/.cache/home-ip-watchdog/last-ip` is only updated on full success so a failure retries. Needs `~/.oci/tg-vpn-resources.env` (for `SL_ID` + `PUBLIC_IP`) and `~/.ssh/id_ed25519`.
