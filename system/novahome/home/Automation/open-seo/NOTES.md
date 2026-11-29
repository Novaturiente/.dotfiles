## Index summary

OpenSEO (open-source Semrush/Ahrefs alternative), Docker standalone stack. Set up 2026-11-27.
PUBLIC since 2026-11-27: Cloudflare tunnel (`../cloudflared/config.yml`) routes seo.novarch.site to http://127.0.0.1:3001, proxied CNAME overrides the tailnet wildcard. Registration closed (sign-up 403), /mcp needs API key. Undo: remove ingress rule, restart cloudflared, delete CNAME.
URL: https://seo.novarch.site (NPM proxy host 23 still used on LAN via Pi-hole; no Authelia, OpenSEO has its own login and `/mcp` needs direct access).
NPM reaches container `web` as `open-seo:80` on network `nginx-proxy-manager_default` (via local `compose.npm.yaml`). Also still on host loopback `127.0.0.1:3001`.
SEO data comes from DataForSEO (paid, per call). Key set 2026-11-27, copied from `DATAFORSEO_API_KEY` in `~/.env` (same value as base64 of `DATAFORSEO_USERNAME:DATAFORSEO_PASSWORD`). If it changes there, copy it again.

## Layout

- Dir is a shallow clone of https://github.com/every-app/open-seo (needed for backup/admin scripts).
- Compose file: `deploy/standalone/compose.yaml`, project name `openseo-standalone`.
- Always `export COMPOSE_FILE=deploy/standalone/compose.yaml:compose.npm.yaml` before `docker compose ...` in this dir. Leaving out `compose.npm.yaml` detaches web from NPM and seo.novarch.site 502s.
- `compose.npm.yaml` is a local untracked file in the clone; keep it on `git pull`.
- Config: `deploy/standalone/.env` (mode 600). `STORAGE_SECRET_KEY` generated at setup; never change it (storage data depends on it).
- `BETTER_AUTH_URL=https://seo.novarch.site`; after changing it, force-recreate `init web crawl-gateway`.
- Containers: `init` (runs once per start, exits 0), `runtime` (mem_limit 2g), `storage` (RustFS), `crawl-gateway`, `web` (nginx).
- Measured at start: ~780 MiB total RAM idle. Docs: 1-2 GiB typical.
- Volumes hold DB + generated secrets (`config` volume). `docker compose down -v` deletes everything.

## Auth

`AUTH_MODE=password`. First visitor creates the admin account; registration then closes.
Use nova@novarch.site for the admin email. Password reset:
`docker compose exec -T runtime node /opt/standalone/admin.mjs reset-password nova@novarch.site` (password on stdin).

## MCP (novacode)

`openseo` in `~/.novacode/mcp.json`, URL `https://seo.novarch.site/mcp`, header `Authorization: Bearer ${OPENSEO_API_KEY}`; key (OpenSEO Settings API key) in `~/.env`, loaded by fish `conf.d/env.fish`. Start novacode from a fresh fish shell after changing it.

## Google Search Console

`GOOGLE_CLIENT_ID`/`GOOGLE_CLIENT_SECRET` set 2026-11-27, copied from `~/.env`. `BETTER_AUTH_SECRET` left unset on purpose (standalone generates one). Google OAuth client redirect URI must be exactly `https://seo.novarch.site/api/gsc/oauth/callback` (GA4: `/api/ga4/oauth/callback`). Consent screen must be Published, else tokens expire every 7 days.

## Add DataForSEO key

Put the "Base64" credential from https://app.dataforseo.com/api-access in `DATAFORSEO_API_KEY=` in `deploy/standalone/.env`, then:
`docker compose up -d --force-recreate init web crawl-gateway`

## Updates and backups

- docker-auto-update pulls + ups this stack weekly. Upstream says back up before updating because DB migrations in `init` can't be rolled back.
- Manual backup (stops app briefly, needs node): `node scripts/celld/backup.mjs backup ./backups/<date>`.
- Not yet covered by `backup/` (daily rsync to /mnt/storage).

## NPM proxy host 23

Made 2026-11-27 by DB insert copied from host 22 (dopbase), forward `open-seo:80`, websockets on; conf `data/nginx/proxy_host/23.conf` sed-copied from 22.conf. DB backup before: `database.sqlite.bak-open-seo`.
