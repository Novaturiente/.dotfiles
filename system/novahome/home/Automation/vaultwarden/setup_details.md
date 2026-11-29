# Vaultwarden

Self-hosted, Bitwarden-compatible password manager (Rust). All of Bitwarden's
paid features are free here: **TOTP authenticator, passkeys (store + login),
hardware/FIDO2 2FA, emergency access, org/collections, attachments**.

## Access model — Tailscale / LAN only

- URL: **https://vault.novarch.site**
- `vault.novarch.site` is covered by the Cloudflare wildcard record
  `*.novarch.site A 100.88.215.101` (the host's **Tailscale IP**, DNS-only / grey
  cloud). So the name only resolves-and-reaches over the tailnet (or on-LAN
  devices that are on Tailscale). There is **no public A record and no port
  forward** — off-tailnet clients get an unreachable 100.x address.
- TLS is the existing NPM **wildcard Let's Encrypt cert** (`*.novarch.site`,
  cert id 1, Cloudflare DNS-01). No per-service cert was issued.

## Stack

- `docker-compose.yml` — `vaultwarden/server:latest`, host **`8222`** → container
  `80`, data bind-mount `./data`, `restart: unless-stopped`, `TZ=Asia/Kolkata`.
  - `DOMAIN=https://vault.novarch.site` — **required** for passkeys/WebAuthn, the
    `/admin` page, and websocket notifications. Must equal the external URL.
  - `SIGNUPS_ALLOWED=true` — open so you can register the first account.
    **Flip to `false` and `docker compose up -d` again once your account exists.**
  - `WEBSOCKET_ENABLED=true` — live sync; served on the main port (no separate
    3012). NPM host has websocket upgrade enabled.
- `admin.env` (gitignored, chmod 600) — holds `ADMIN_TOKEN`, an **Argon2id PHC
  hash** (OWASP preset: m=19456, t=2, p=1). Compose interpolates env-file values,
  so every literal `$` is written as `$$`; Compose collapses it back to one `$`.
- `data/` (gitignored) — SQLite vault DB, RSA keys, attachments, icon cache.
  Backed up by `~/Automation/backup` (not excluded) → the vault DB lands on
  `/mnt/storage`. **This is the only copy of your encrypted vault — keep the
  backup healthy.**

## Reverse proxy (NPM)

Proxy host **id 7** in NPM: `vault.novarch.site` → `172.17.0.1:8222`, scheme http,
cert id 1 (wildcard), **websockets on**, block-exploits on, force-SSL on.
Because NPM's admin password isn't stored here, the host was created by inserting
the DB row + writing `data/nginx/proxy_host/7.conf` (cloned from the gotify host)
and `nginx -s reload`, rather than via the API. It shows up in the NPM UI
normally and can be edited there. DB backup made at
`nginx-proxy-manager/data/database.sqlite.bak-vaultwarden`.

## Admin panel

`https://vault.novarch.site/admin` — log in with the **admin secret** (the
plaintext that hashes to `ADMIN_TOKEN`, stored in your password manager, NOT in
this repo). Use it to watch users, tweak settings, and confirm SMTP if you add it.
To rotate: generate a new secret, hash with the OWASP preset, put `$$`-escaped
hash in `admin.env`, `docker compose up -d`.

## Client setup

In the Bitwarden apps/extensions choose **Self-hosted**, server URL
`https://vault.novarch.site`, then log in. Passkeys ("log in with passkey" and
storing passkeys in items) and the built-in TOTP authenticator work once you're
connected over the tailnet.

## Common ops

```bash
cd ~/Automation/vaultwarden
docker compose logs -f          # tail logs
docker compose up -d            # apply env changes / recreate
docker compose pull && docker compose up -d   # update image
```

After creating your account, lock signups:
```bash
# edit docker-compose.yml: SIGNUPS_ALLOWED=false
docker compose up -d
```
