# lms-routing-watch

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

`run.sh` + 10-min timer, permanent: checks every LMS path on learning.eecglobal.com is served by the LMS, not the lms-seo Astro site (live probes incl. Zoom SDK and pdf.js files, EEC-Learning vs lms-seo path lists on GitHub, Coolify label rule vs `npm run traefik-rule`). Gotify after 2 failing runs, and on recovery. Detail: `lms-routing-watch/NOTES.md`.


Permanent watch that `learning.eecglobal.com` keeps serving every LMS path from the LMS (Coolify app `eec-learning`) and not from the lms-seo Astro site (Coolify app `dpc74dxg3gnydpjs4n34jly1`), which owns every other path. Added 2026-11-02 after `/zoom-sdk` and `/pdfjs` were missing from the routing rule and Zoom live classes broke.

## What a run checks (`watch.sh`)

1. **Live:** runs lms-seo `scripts/ops/check-lms-routing.mjs` from a shallow clone of lms-seo `main` (`~/.cache/lms-routing-watch/lms-seo`). Every LMS top-level path and every probe file (Zoom `.wasm`, pdf.js worker, `/_next`, login page...) must answer without lms-seo's `X-Served-By: lms-seo` header; probes must be below 400.
2. **Lists:** EEC-Learning `lib/routing/rootPaths.json` on `main` (via `gh api`) equals lms-seo `src/data/routing/lms-paths.json` `paths`.
3. **Labels:** both lms-seo Coolify routers `lms-seo-main-http` and `-https` carry exactly the rule `npm run traefik-rule` prints (catches hand edits).

## Alerts (`run.sh`)

- Gotify priority 8 "LMS routing broken" after **2 failing runs in a row** (one retry per URL already happens inside the check), with the failing lines. Priority 5 "OK again" on recovery.
- `state` = consecutive failing runs. `watch.log` = one line per run, trimmed to 2000 lines.
- Credentials: `COOLIFY_URL`/`COOLIFY_API_KEY` from `~/.env`, `GOTIFY_*` from `docker-auto-update/.env`; `gh` must stay logged in.

## Fixing an alert

- Live failure with `lms-seo` in the line: the path is routed to Astro. Paste `npm run traefik-rule` (in lms-seo) into both rule labels and redeploy lms-seo.
- Live failure with `lms` and a 404: the LMS lost the file (image built without it, e.g. the 2026-11-02 `public/` copy bug), or the probe is stale after an SDK upgrade; update `probes` in lms-seo.
- Lists differ: a repo added a path; update the other repo's list, then the labels.

Run by hand: `~/Automation/lms-routing-watch/watch.sh`. Units are symlinked into `~/.config/systemd/user/`.
