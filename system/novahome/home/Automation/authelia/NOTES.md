# Authelia + lldap (single sign-on)

## Index summary

Set up 2026-11-25. One login for `*.novarch.site`. **lldap** (`lldap/lldap:stable`) is the user store. **Authelia** (`authelia/authelia:4.39`) is the portal at `https://auth.novarch.site` (NPM proxy host 12). Both containers join NPM's `nginx-proxy-manager_default` network and publish no host port. lldap web UI: `https://users.novarch.site` (host 18, behind Authelia + lldap's own admin login).

- User `nova` (email `novaturiente@proton.me`, matching the Immich account), groups `lldap_admin` + `jellyfin`. Initial password in `secrets/nova_initial_password`; change it in the lldap UI and keep it in Vaultwarden. Password reset in Authelia is off; change passwords in lldap.
- lldap admin `admin`, password `secrets/ldap_admin_password`. Authelia and Jellyfin bind as this user.
- Every secret is a mode-600 file in `secrets/`, passed to the containers via `*_FILE` env vars. `oidc.key` is the OIDC signing key (RSA 2048).
- Policy: `default_policy: deny`; `two_factor` for `npm.` and `users.` (admin UIs; without any two_factor rule Authelia hides its 2FA/passkey settings page); `one_factor` (password or passkey) for the rest of `*.novarch.site`; `bypass` for `^/api` on sonarr/radarr/prowlarr so phone apps with `X-Api-Key` work. Network-based rules are useless here: NPM sees every client as `172.24.0.1` (docker-proxy), so LAN and tailnet look the same.
- Sessions: 12 h, or 1 month with "Remember me". Passkey login is enabled (`webauthn.enable_passkey_login`).
- No mail server: one-time codes for enrolling TOTP or a passkey land in `data/notification.txt` (`tail -30 data/notification.txt`).

## NPM wiring

NPM has no native forward-auth. The snippets live in `nginx/` here (source of truth) and are copied to `/data/nginx/snippets/` in the NPM container:

```
docker cp nginx/authelia-location.conf nginx-proxy-manager:/data/nginx/snippets/
docker cp nginx/authelia-authrequest.conf nginx-proxy-manager:/data/nginx/snippets/
docker exec nginx-proxy-manager sh -c 'nginx -t && nginx -s reload'
```

A protected host has `include /data/nginx/snippets/authelia-authrequest.conf;` in its **Advanced** field (`proxy_host.advanced_config`) and in its generated conf right after the `error_log` line. It works at server level, so NPM's generated `location /` is untouched. The authz subrequest strips the client's `Authorization` header: Beszel (PocketBase) sends its own token there, and Authelia judged that instead of the session cookie, so every API call got a 302 and Beszel showed "No systems found". The authz upstream is a variable, so nginx still loads when Authelia is down (protected sites then return 500 rather than taking nginx down).

Protected hosts: 5 qbit, 10 npm, 14 sonarr, 15 radarr, 16 prowlarr, 17 omniarr, 18 users, 19 home, 20 beszel. (21 `mail.` was added and soft-deleted on 2026-11-25 with the removed mail-triage service.) **Not** protected (own login, native apps): immich, jellyfin, vault, gotify, cloud. To protect another host: set the Advanced field in the NPM UI (it regenerates the conf), or add the DB column + conf line by hand as above.

## Per-service integration

- **Sonarr/Radarr/Prowlarr:** `AuthenticationMethod` = `External` in each `config.xml`. Their own login is gone. Direct ports (`127.0.0.1` / `100.88.215.101`) are therefore open to the tailnet without a login; the API still needs the key.
- **qBittorrent:** joined the NPM network; NPM forwards to `qbittorrent:8090`. `WebUI\AuthSubnetWhitelist=172.24.0.0/16` skips its login for NPM (and other containers on that network). Direct `:8090` from LAN/tailnet still asks for the password, so phone apps use the direct port.
- **Dopbase (2026-11-25):** OIDC client `dopbase`, secret `secrets/dopbase_oidc_secret` (hash in `.hash`), `client_secret_basic`, redirect `https://dopbase.novarch.site/api/v1/auth/sso/callback`, `consent_mode: implicit`. Dopbase side: `DOPBASE_SSO=true` in its unit; issuer/client set in its Admin UI → Single sign-on. Root is linked by Dopbase's test sign-in (not by email). Not forward-auth: the host stays open so the CLI works.
- **Immich:** OIDC client `immich`, secret `secrets/immich_oidc_secret` (hash in `.hash`, used by Authelia). Set in Immich's `system_metadata` `system-config` → `oauth` (button "Login with Authelia", `autoRegister: false`, password login kept on). Accounts match by email. Phone app redirect `app.immich:///oauth-callback` is allowed. `consent_mode: implicit` skips the consent screen.
- **Jellyfin:** LDAP Authentication plugin 24.0.0.0, server `lldap:3890`, users must be in group `jellyfin`, admins = `lldap_admin`, `CreateUsersFromLdap` off. Jellyfin joined the NPM network for this. User `nova` uses the LDAP provider (SSO password); `bro` stays local. Hidden local fallback admin `local-admin`, password `secrets/jellyfin_fallback_admin`.
- **OpenCloud: not integrated.** Switching it to an external IdP turns off its built-in login and maps users by claim; the existing account is `admin`, not `nova`, so a wrong mapping gives an empty new account. Do it only with a tested user mapping and a data backup.

## LAN DNS

Pi-hole on the OCI VPS (the router's DNS) answers every `*.novarch.site` name with the LAN IP: `misc.dnsmasq_lines = ["address=/novarch.site/192.168.220.100", "server=/watch.novarch.site/#"]` (the second line keeps the Cloudflare tunnel name public). Public DNS still points the wildcard at the Tailscale IP `100.88.215.101`. The stale proxied `auth.novarch.site` CNAME to the tunnel was deleted from Cloudflare on 2026-11-25. **novahome gets its LAN IP by DHCP**; if it changes, update that Pi-hole line.

## Recovery

- Authelia down: protected sites return 500. Use direct ports over Tailscale, or remove the include from a host.
- Locked out of the SSO account: reset the password with `docker exec lldap /app/lldap_set_password --base-url http://localhost:17170 --admin-username admin --admin-password "$(cat secrets/ldap_admin_password)" --username nova --password '<new>'`.
- Lost passkey/TOTP device: delete the user's registrations with `docker exec authelia authelia storage user webauthn delete nova --all --config /config/configuration.yml` (or `storage user totp delete nova --config /config/configuration.yml`).
