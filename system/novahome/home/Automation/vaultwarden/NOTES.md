# Vaultwarden

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

Compose stack, Bitwarden-compatible server on `:8222`, served at `https://vault.novarch.site` (Tailscale/LAN only). Registration closed (`SIGNUPS_ALLOWED` and `INVITATIONS_ALLOWED` both false); single account `novaturiente@proton.me`; `ADMIN_TOKEN` is an Argon2id hash in `admin.env`. `./data` is the only copy of the encrypted vault — backed up by the dedicated `sqlite3 .backup` step. Detail: `vaultwarden/NOTES.md`, `vaultwarden/setup_details.md`.


Moved out of `~/Automation/CLAUDE.md` on 2026-08-27 to keep that file a terse index. Full detail lives here.

Docker Compose stack running **Vaultwarden** (`vaultwarden/server`, Rust Bitwarden-compatible server) so all of Bitwarden's paid features (TOTP authenticator, passkeys store+login, FIDO2 2FA, emergency access, orgs) are free. Host **`8222`** → container `80`, data bind-mount `./data` (SQLite vault DB + RSA keys — gitignored; **backed up** by `backup/` via a dedicated Vaultwarden step that uses `sqlite3 .backup` for a WAL-consistent DB copy → `/mnt/storage/Vaultwarden_backup/`; this is the only copy of the encrypted vault). `DOMAIN=https://vault.novarch.site` (required for passkeys/WebAuthn + `/admin` + websockets). **Registration is closed**: `SIGNUPS_ALLOWED=false` **and** `INVITATIONS_ALLOWED=false` — the second is required too, since an org invite would otherwise still create an account for an unregistered address. The single account is `novaturiente@proton.me`; adding another now means flipping `SIGNUPS_ALLOWED` back on temporarily, or inviting from `/admin`. `ADMIN_TOKEN` is an Argon2id PHC hash (OWASP preset) in gitignored `admin.env` with each literal `$` written `$$` (Compose interpolates env-file values). **Tailscale/LAN-only**: served at `vault.novarch.site` via the Cloudflare wildcard `*.novarch.site → 100.88.215.101` (host Tailscale IP, DNS-only) — no public A record / port-forward. TLS is NPM's existing `*.novarch.site` wildcard cert (id 1). NPM **proxy host id 7** (`vault.novarch.site` → `172.17.0.1:8222`, websockets on) was created by direct DB insert + cloned `data/nginx/proxy_host/7.conf` + `nginx -s reload` (NPM admin password not stored here); DB backup at `nginx-proxy-manager/data/database.sqlite.bak-vaultwarden`. Notes in `vaultwarden/setup_details.md`.
