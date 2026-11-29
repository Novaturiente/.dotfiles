# OpenCloud

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

Compose stack, OpenCloud 7.5 file storage at `https://cloud.novarch.site` (tailnet/LAN only, via the `*.novarch.site` wildcard A record). Replaced Seafile 2026-09-12. **Publishes no host port** — it joins `nginx-proxy-manager_default` so NPM proxies to the container name `opencloud:9200`, which is why no ufw rule was needed; only `127.0.0.1:9200` is bound, for local checks. NPM proxy host id 13 has `block_exploits` off and `client_max_body_size 0;` or WebDAV and big uploads break. Data and config on the external disk at `/mnt/storage/opencloud`. Detail: `opencloud/NOTES.md`.


Single-container OpenCloud (`opencloudeu/opencloud-rolling:7.5.0`), the Go rewrite of
ownCloud. Replaced Seafile on 2026-09-12; Seafile held no user files, so nothing was
migrated.

## Topology

- The container joins the **`nginx-proxy-manager_default`** docker network as an
  external network and is **not published on a host port** except `127.0.0.1:9200`
  for local `curl` checks. Nginx Proxy Manager therefore proxies to the container
  name, `opencloud:9200`, over the shared bridge.
- This sidesteps the host ufw rule that a host-published upstream port would need
  (`ufw allow from 172.16.0.0/12 to any port <p> proto tcp`), whose absence shows up
  as a 60 s hang then 504.
- Public URL `https://cloud.novarch.site`. The zone already carries a wildcard
  `*.novarch.site` A record pointing at the Tailscale IP `100.88.215.101`, so no DNS
  record was created and the host is reachable from the tailnet and LAN only.

## Proxy host

NPM proxy host **id 13**, created by direct SQLite insert plus a hand-generated
`data/nginx/proxy_host/13.conf` (sed'ed from `7.conf`), per the recipe in
`../nginx-proxy-manager/NOTES.md`. Differences from the other hosts:

- `forward_host` is the container name `opencloud`, not `172.17.0.1`.
- `block_exploits` is **off** and `advanced_config` sets `client_max_body_size 0;`
  — nginx's exploit ruleset trips on legitimate WebDAV verbs and paths, and a body
  size cap would break large uploads.
- `allow_websocket_upgrade`, `http2_support`, `ssl_forced` and
  `trust_forwarded_proto` are on, certificate id 1 (the `*.novarch.site` wildcard).

Database backup taken before the insert: `data/database.sqlite.bak-preopencloud`.

## Config and secrets

- `opencloud init` runs on every start with `|| true`; it writes
  `/etc/opencloud/opencloud.yaml` with random service secrets on first boot and
  fails harmlessly afterwards. That file is the **only** copy of those secrets.
- `PROXY_TLS=false` because NPM terminates TLS; `OC_URL` must match the public URL
  exactly or the OpenID Connect issuer and redirect URIs are wrong and login loops.
- Admin user is `admin`; its password is `INITIAL_ADMIN_PASSWORD` in the mode-600
  `.env`. `IDM_ADMIN_PASSWORD` only seeds it on first init — changing `.env` later
  does nothing, use the web UI.
- Password policy is left at the upstream default: 8 characters with at least one
  each of upper, lower, digit and special.

## Storage

Both volumes are on the external disk: `/mnt/storage/opencloud/config` (the yaml)
and `/mnt/storage/opencloud/data` (blobs under `storage/users/users/<user-uuid>/`).
`backup-automation.sh` does **not** need a new rule — it copies `~/Automation` (so
the compose file and `.env`) to `/mnt/storage`, and the bulk data already lives
there.

## Verification done at install

- `https://cloud.novarch.site/status.php` returns `installed: true`,
  `productversion: 7.5.0`.
- `/.well-known/openid-configuration` reports `issuer: https://cloud.novarch.site`.
- Browser login as `admin` reaches the personal space file list.
- A 5 MB `PUT` to `/remote.php/dav/files/admin/` returned `201` and the blob
  appeared under `/mnt/storage/opencloud/data/storage/users/users/<uuid>/`;
  `DELETE` returned `204`.

## Not set up

- **Collabora / web office** — deliberately skipped. Adding it means a second
  container, a second hostname and the WOPI handshake.
- **SMTP** — no mail server configured, so notification and share emails are dead.
  `NOTIFICATIONS_SMTP_*` in the upstream compose file is where they would go.
- **Public exposure** — not on the Cloudflare tunnel, tailnet only.
