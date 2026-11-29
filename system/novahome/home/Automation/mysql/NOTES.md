# mysql

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

Compose stack, MySQL 8.0 (matches the DigitalOcean managed version) for local app testing, on `127.0.0.1:3306` only — loopback-bound, not on the tailnet. Databases `eec` and `lms-practice` (second one created by `init/01-dbs.sql`, runs only on an empty `./data`). App user `dev` has ALL on `*.*` so Prisma can create shadow DBs; creds in mode-600 `.env`. `./data` is throwaway test data, excluded from `backup-automation.sh`. Reset: `docker compose down && sudo rm -rf data && docker compose up -d`.
