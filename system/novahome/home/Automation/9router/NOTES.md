# 9router (trial)

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

TRIAL (2026-10-26): compose stack, 9router (upstream of OmniRoute) to test as its replacement. Host `:20129` bound to `127.0.0.1` and the Tailscale IP only (OmniRoute owns `:20128`); `/v1` needs an API key (`REQUIRE_API_KEY=true`). Secrets in mode-600 `.env`, SQLite in `./data`. **Hermes' default model is combo `hermes` here** (`model:` in `~/.hermes/config.yaml`). Sidecar `9router-callback` exposes the OAuth callback on `127.0.0.1:1455`. Detail, rollback: `9router/NOTES.md`.


Trial of [decolua/9router](https://github.com/decolua/9router), the upstream project OmniRoute was forked from, to decide whether it can replace `../omniroute/`. Set up 2026-10-26, image `decolua/9router:latest` (0.5.111 at setup).

## Access

| What | URL |
|---|---|
| Dashboard (local) | `http://127.0.0.1:20129` |
| Dashboard (Tailscale) | `http://100.88.215.101:20129` |
| OpenAI-compatible API | `http://127.0.0.1:20129/v1` (needs a Bearer key from the dashboard) |
| Health | `http://127.0.0.1:20129/api/health` |

Login password: `INITIAL_PASSWORD` in mode-600 `.env` (only until a password is saved in the dashboard).

## Choices

- **Host port 20129**, because OmniRoute owns 20128. Container still listens on 20128.
- **Bound to `127.0.0.1` and the Tailscale IP only**, not `0.0.0.0`: no LAN exposure and no ufw rule needed (`tailscale0` has a blanket ACCEPT).
- `.env` sets `JWT_SECRET`, `API_KEY_SECRET`, `MACHINE_ID_SALT` to random values; upstream defaults for the last two are public strings, so leaving them would make generated API keys forgeable.
- `REQUIRE_API_KEY=true`: `/v1/*` returns 401 without a key (upstream default is open).
- Cloud sync to 9router.com is off by default (`cloudEnabled: false`); leave it off.
- State in `./data` (SQLite at `data/db/data.sqlite`, created on first use). Covered by the daily `~/Automation` rsync; no dedicated `sqlite3 .backup` step yet.
- Skipped the upstream Headroom sidecar (token-compression proxy, `ghcr.io/chopratejas/headroom`). Add it only if the trial needs that feature.

## Codex (ChatGPT) OAuth login from the laptop

OpenAI redirects the browser to `http://localhost:1455/auth/callback`, a fixed URI. 9router's listener for it binds the container's own `127.0.0.1:1455`, which Docker cannot publish. The `9router-callback` socat sidecar shares 9router's network namespace and re-exposes it as host `127.0.0.1:1455`. For a login from `novarch`, run a reverse tunnel from novahome first, then connect Codex in the dashboard:

```
ssh -N -o ExitOnForwardFailure=yes -R 1455:127.0.0.1:1455 -R 20129:127.0.0.1:20129 novarch
```

Other OAuth providers (Antigravity and most others) redirect to `http://localhost:<dashboard port>/callback` and only auto-complete when the dashboard itself is opened as `http://localhost:20129` on the laptop, hence the second forward. Do OAuth logins from that URL, not the Tailscale IP.

The listener only exists for 5 minutes after clicking Connect, so a probe outside a login returns nothing; that is normal. Stop the tunnel after login.

## Hermes

Since 2026-10-26 Hermes' default model goes through 9router: `model:` in `~/.hermes/config.yaml` has `base_url: http://127.0.0.1:20129/v1`, `default: hermes`, and the 9router API key named `hermes`. A matching `9router` entry was added to `custom_providers`. `hermes` is a 9router combo (fallback strategy) created in the dashboard, with `cc/claude-opus-5-5` first, then `cx/gpt-6.1-sol`. On this Antigravity account only the `ag/gemini-*-flash*` models work; Pro, Argon and Claude models return 404 `Requested entity was not found.`

Rollback to OmniRoute: set `model:` back to `api_key` from the `Local (localhost:20128)` entry, `base_url: http://localhost:20128/api/v1`, `default: auto/best-reasoning`, then `systemctl --user restart hermes-gateway.service`.

## Ending the trial

- **Keep 9router:** move providers/keys over, stop OmniRoute, add a `sqlite3 .backup` step to `backup/backup-automation.sh`, update `CLAUDE.md`.
- **Drop it:** `docker compose down`, delete this directory, remove its `CLAUDE.md` entry.
