# mcp-email

## Index summary

Mailbox access for agents: [mcp-email-server](https://github.com/Wh1isper/mcp-email-server) v1.15.0 (Docker image `ghcr.io/wh1isper/mcp-email-server:1.15.0`), run as a **stdio** MCP server by Hermes only (work mail: no other agents). No port, no NPM host, no long-running container: each client session starts its own `docker run --rm`.

## Files

- `mail-mcp` — wrapper. No args = MCP stdio server. With args = management CLI (`./mail-mcp account list`, `./mail-mcp config policy`).
- Catalog + credentials: `~/.config/mcp-email-server-container/managed.sqlite3` (dir mode 700). On Linux, managed secrets sit in the `managed_secret` table of that SQLite file, protected by file mode (no OS keyring on Linux). Treat the file as a secret.

## Registered in

- Hermes: `mcp_servers.email` in `~/.hermes/config.yaml` (restart the Hermes gateway to load it in running sessions).
- Not in novacode (removed 2026-11-25: work mail stays Hermes-only).
- Accounts, category = name prefix (`work-*` / `personal-*`; agents tell them apart only by name, all agents see all accounts): `work-gmail` (eecglobal.dev@gmail.com, app password) and `work-eec` (development@eecglobal.com), both `account test` passed 2026-11-25. `personal-gmail` planned (user adds it). Rename: `account update OLD --expected-revision N --name NEW`.
- Schedules/digests: user configures them in Hermes (`hermes cron`), not here.
- Hermes cron job `b530038072cc` "Mail digest to Homepage" (every 60m, deliver `local`, workdir this dir, added 2026-11-25): checks mail from the last 70 min, `work-gmail` INBOX only, skipping `@eecglobal.com` senders and the `EEC` label, and all of `work-eec` except Sent/Drafts/Deleted. It posts each important mail with `mail-notify` and is read-only. Already-checked message-ids are kept in `.digest-seen`, the last 2000. Edit it with `hermes cron edit b530038072cc`; run outputs are in `~/.hermes/cron/output/b530038072cc/`.

## Permissions

- Global policy `allowed_mutations=organize`: agents may mark read, flag, tag, **move, archive and create folders**. They may not delete, send, draft or append. Check: `./mail-mcp config policy`.
- All 21 tools still appear in tool lists; the grant is enforced when a tool is called.
- Read-only for one account: `./mail-mcp account show NAME --json` (get revision), then `./mail-mcp account update NAME --expected-revision N --allowed-mutations ''`.
- Attachment download/content is off (policy default).

## Accounts

Add over an interactive ssh session so the password prompt is hidden (the wrapper adds `-t` only when stdin is a terminal):

    ssh -t novahome '~/Automation/mcp-email/mail-mcp account add gmail --email YOU@gmail.com --full-name "Name" --imap-host imap.gmail.com'
    ssh -t novahome '~/Automation/mcp-email/mail-mcp account add work --email YOU@eecglobal.com --full-name "Name" --imap-host mail.eecglobal.com'
    ~/Automation/mcp-email/mail-mcp account test gmail

- Gmail needs a 16-character app password (Google account with 2-Step Verification).
- No SMTP configured: sending is impossible regardless of grants.
- Outlook/Hotmail: not supported (Microsoft requires OAuth for IMAP; this tool has none).
- Work mail content reaches whichever cloud model the agent uses (Hermes → 9router); needs company-policy approval.

## Homepage Mail panel

Mail no longer goes through Gotify (2026-11-25, user's choice: no phone push for mail). `./mail-notify ACCOUNT "Title" "Body" [priority] [message-id]` appends an item to `feed/items.json` (newest 50 per mailbox, flock-guarded). The same script, run as `mail-notify serve` in the `mail-feed` container (`../dashboard/docker-compose.yml`, NPM network, no host port), serves `/mail-action/items/ACCOUNT` to Homepage, `/mail-action/open/ID` (removes the item, 302 to its mail) and `/mail-action/clear/ACCOUNT` (empties that list, 302 to Homepage). NPM host 19 routes `home.novarch.site/mail-action/` there behind Authelia. The message-id becomes a Gmail `?authuser=ADDR#search/rfc822msgid:` link (`/mail/u/ADDR/` gave Gmail "Temporary Error (404)"). `work-eec` has no webmail link; `personal-gmail` gets one once its address is set in `GMAIL_ADDR`. A new account needs a `GMAIL_ADDR` entry, a Homepage card and an entry in `homepage/custom.js` (Clear button). Script edits need `docker restart mail-feed`. The old Gotify apps 4-6 and `.gotify_token_*` files are unused. Hermes cron prompts call it once per item that needs attention, with a short title (e.g. `Rahul: contract to sign`).

## Upgrade

Bump the tag in `mail-mcp`. Not covered by `docker-auto-update` (no running container), so updates are manual. Read release notes first; the docs' own example pins an old version (1.6.2) that lacks mutation grants.
