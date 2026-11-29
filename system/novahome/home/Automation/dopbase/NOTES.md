# Dopbase

## Index summary

Team secrets manager (project → environment → secret), set up 2026-11-25. Release binary **v0.2.0** at `~/.local/bin/dopbase` (sha256 checked against the release `checksums.txt`), run by systemd user unit `dopbase.service` (this dir, symlinked into `~/.config/systemd/user/`). Binds **`172.17.0.1:8840`** (docker0 only, so neither loopback nor tailscale0 serves plain HTTP). NPM proxy host **22** serves `https://dopbase.novarch.site` with the wildcard cert. **Not behind Authelia**: the CLI talks to the API directly and can't pass forward-auth. Admin UI and API share that URL; health: `/api/v1/health`.

## Layout and keys

- Data dir is the docs default **`~/.dopbase`**: `dopbase.db` (SQLite), `master.key`, `server.toml`, `config.toml`, `backups/`.
- The user chose the default layout, so **`master.key` sits next to the DB**. Anyone with a copy of that folder can decrypt everything. Never copy `~/.dopbase` to a Samba-visible path.
- Backed up daily by `backup-automation.sh` (since 2026-11-25) to `/mnt/storage/home-secrets_backup/dopbase/`: DB via `sqlite3 .backup`, plus `master.key` and config. Key travels with the DB, so that folder alone decrypts everything.
- Unit settings: `--public-url https://dopbase.novarch.site`, `DOPBASE_TRUSTED_PROXIES=172.16.0.0/12` (audit log records real client IPs from NPM's `X-Forwarded-For`), `DOPBASE_RBAC=true` (people, groups, grants on). `Restart=on-failure` covers docker0 not existing yet at boot.
- No ufw rule was needed: NPM reached `172.17.0.1:8840` with 200 on first try.

## Operating

- Logs: `journalctl --user -u dopbase`. The first start printed the one-time setup token there.
- Root account: `nova@novarch.site`, created 2026-11-25 with `dopbase --json server setup` (service stopped first; only one process per data dir). Generated password was written to `~/dopbase-root.json` (mode 600) for the user to move into Vaultwarden and delete.
- On novahome the CLI client shares `~/.dopbase` with the server, so `dopbase client connect` refuses ("foreground Dopbase server running from /home/nova/.dopbase"). `~/.config/fish/conf.d/dopbase.fish` sets `DOPBASE_URL=https://dopbase.novarch.site` instead.
- SSO: `DOPBASE_SSO=true`; Authelia OIDC client `dopbase` (see `../authelia/NOTES.md`), issuer `https://auth.novarch.site`. Root (`nova@novarch.site`) is linked to Authelia user `nova` by the test sign-in. Password login kept (no "Require single sign-on"): root needs it when Authelia is down, and the CLI login on headless novahome is password-based.
- Down while NPM is down (e.g. `~/game-mode.sh`), even though the unit itself keeps running.
- Upgrades: back up DB and key first; 0.1.x → 0.2.0 needed backup/restore, expect more breaking upgrades before 1.0. Read release notes before replacing the binary.
- NPM DB backup before adding host 22: `nginx-proxy-manager/data/database.sqlite.bak-dopbase`.

## Developer use

Each developer (machine on LAN or tailnet), once:

```bash
dopbase client connect https://dopbase.novarch.site   # interactive y/n, no bypass
dopbase login
dopbase run <project>/<env> -- npm run dev
```

Coding agents get a personal or AI-agent token with **Names only** (`metadata`) level via `DOPBASE_URL` + `DOPBASE_TOKEN`; give `read` only on the environment a task needs.
