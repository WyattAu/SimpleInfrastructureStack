# Plan: Postgres consolidation on the services host

Status: proposal 2026-12-22. Owner: services01 (VM 165).

## Problem

services01 runs ~6 independent Postgres instances (one per stack):

| Stack | Instance | Notes |
|---|---|---|
| forgejo | operations-postgres-forgejo | max_connections raised to 120 (2026-12-21) |
| keycloak | iam-postgres | small |
| taiga | project-management postgres | |
| rss | rss-postgres | |
| immich/photos | immich postgres | vector extension |
| collaboration | collaboration-postgres | data is pg18, compose pinned 17 |

Each instance costs RAM (shared_buffers, work_mem per client), disk
duplication of the postgres binaries, and an update surface. Several ran
out of connections under load, one had a version mismatch with its data.

## Options

1. **Keep per-stack instances** (status quo): isolation, one failure

   domain each, but ~6x idle overhead.

2. **One shared cluster, per-app databases + roles**: one postgres

   container, schema-per-app; big RAM saving; single point of failure.

3. **One shared cluster on `pgrust`** (the estate Postgres): dogfood the

   product at home; risk: pgrust maturity vs production data.

4. **Hybrid**: shared cluster for the small apps (keycloak, taiga, rss),

   dedicated for forgejo (largest) and immich (extensions).

## Recommendation

Start with **4 (hybrid)**, moving the smallest instances first:
keycloak -> shared cluster on stock postgres:17. Then evaluate
immich (vector extension compatibility) and forgejo (largest, busiest).
Keep `pgrust` as a parallel instance for its own dogfood tests, not as
the primary until it passes the same workloads.

## Steps (per moved instance)

1. pg_dumpall db + roles of the source instance.
2. Create role/db on target with identical names.
3. Restore, start the app against the target (app.ini HOST = 192.168.0.136:<port>).
4. Keep the source container stopped for 48h, then remove its volume.
5. Track in this doc's table.

## Success criteria

- services01 RAM down >= 2G at steady state.
- No app connection errors for 7 days.
- One `docker compose pull` updates all apps' DBs at once.
