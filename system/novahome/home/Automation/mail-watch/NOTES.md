# mail-watch

## Index summary

Every 5 min, checks the Stalwart mail server `mail.eecglobal.com` (Coolify service `email-server`, uuid `hkbtzjfrhr22royreg0tdw51`, on the Coolify droplet `139.59.75.32`). Read-only. Gotify alert (priority 8) after 2 failed runs in a row, one "recovered" message when it passes again.

## Checks

- HTTPS `/healthz/live` returns 200 (web admin + JMAP route through Coolify's Traefik).
- IMAPS 993 and SMTPS 465 greet. Port 25 is not checked: the home ISP blocks outbound 25.
- A `Too many open files` error in the server log in the last 15 min (cause of the 2026-11-20 outage).
- Any queued message retried 8+ times.

The management API calls go through `~/.novacode/skills/stalwart/stalwart.sh` (API key `STALWART_API` in `~/.env`). Gotify credentials come from `docker-auto-update/.env`.

## Files

- `run.sh`: the check. `state`: consecutive failure count. `watch.log`: one line per failed run.
- `mail-watch.service`, `mail-watch.timer`: symlinked into `~/.config/systemd/user/`.

## Server-side hardening done 2026-11-21

- Image pinned to `stalwartlabs/stalwart:v0.15.5` (was `latest`; a fresh pull of `latest` = v1.x, which cannot open this data).
- `ulimits nofile 65536` in the compose (was 1024; ran out on 2026-11-20 and mail stopped for ~30 h).
- Coolify port override `{"https://mail.eecglobal.com":8080}` must stay; without it Traefik routes to port 25 and HTTPS returns 500.

## Commands

```bash
systemctl --user start mail-watch.service   # run once now
tail ~/Automation/mail-watch/watch.log
```
