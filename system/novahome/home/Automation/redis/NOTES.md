# redis

## Index summary

_Moved here from `~/Automation/CLAUDE.md` on 2026-11-08 when that file became a short index._

Compose stack, standalone Redis 8 (alpine) cache on `127.0.0.1:6379` only — loopback-bound, not exposed on the tailnet. Capped at `--maxmemory 1gb` with `allkeys-lru` eviction, RDB snapshots to `./data` (`--save 900 1`), AOF off. Unrelated to the `immich_redis` valkey sidecar, which publishes no host port.
