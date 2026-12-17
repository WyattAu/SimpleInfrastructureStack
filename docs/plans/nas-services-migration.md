# nas-services-migration

status: active
updated: 2026-12-17 rev: 1

## Decision (operator-approved 2026-12-17)

Move all service stacks off TrueNAS (192.168.0.110) to a dedicated
services VM on hosting01 PVE. NAS becomes storage/backup-only (ZFS
pool, snapshots, restic repo, shares). Compile/test workloads stay on
hosting01 + CachyOS — NAS rejected as build server (HDD pool, 98%
full; build IO worsens the exact ingest problem that filled the pool).

Evidence driving the decision (2026-12-16/17 incident chain):
- TrueNAS docker network DB corrupted twice in one day (kv wipes).
- VM container ran 17h with zero network attach; alerting dark.
- Pool-full killed all 64 services at once (backup ingest vs services
  share one pool; ix-apps/docker data-root on the same pool).
- Runners already left the NAS (git exhaustion → CachyOS).

## State

| # | Task | Status | Evidence | Next |
|---|------|--------|----------|------|
| 1 | Pool emergency: clear vzdump snapshot pins | done | `zfs destroy vzdump@auto-2026-12-14_01-00` (28.7G); zpool 95% 43.9G free; ix-apps avail 28.7G | — |
| 2 | Docker daemon restart after kv wipe | active | bg shell sh_282e6192d001 | verify 64 containers up |
| 3 | Fleet verification + publishes diff (rule 4) | pending | — | after #2 |
| 4 | Phase 0: inventory (stacks, networks, ports, secrets, tunnel hostnames) | pending | — | script output → `ops/migration/inventory.md` |
| 5 | R730 capacity survey + services-vm sizing | done | RAM 39G w/ 23G alloc-hoard (build-vm 32G alloc uses 2.4G); rpool 3.1T free HDD-zfs; sizing below | shrink build-vm → 8G before services-vm create |
| 6 | Provision services-vm per VM-DEPLOYMENT-GUIDE | blocked | spec ready: `terraform/hosting/services01.tf` + `ops/hosting/services01-user-data.yaml` (`6254928`); gate = NAS docker stable (incident) then build-vm shrink | apply terraform after gate |
| 7 | Move edge: tunnel + traefik + iam-keycloak + authbox | pending | — | first cutover |
| 8 | Move forge: forgejo + operations-postgres + registry | pending | — | after #7 |
| 9 | Move monitoring stack | pending | — | after #7 |
| 10 | Move apps (ocis/documents/photos/books/calibre/rss/matrix/vaultwarden/headscale/vpn/office/webhook/homepage/utility/updater/taiga/security/dogfood) | pending | — | per-stack |
| 11 | Move ERPNext (heaviest, last) | pending | — | after #10 |
| 12 | NAS demotion: docker off, ix-apps retired, storage-only | pending | — | after 48h green on each stack |

## Migration contract (reproducibility rules)

1. Per stack: compose + `.env.example` committed to repo; real `.env`
   rsync'd to guest at 0600; secrets never enter the repo.
2. Data: zfs send dataset-per-stack (NAS → guest local) or rsync during
   a stopped window; checksum after copy.
3. Bring-up from scratch = compose up -d + healthcheck per stack; must
   be documented per stack in the migration doc.
4. Tunnel: same tunnel ID (4efe9873), `config.yml` + `credentials.json`
   move with the edge stack; zero DNS changes.
5. Rollback: NAS stacks are stopped, NOT removed, until each stack has
   48h green on the R730.
6. Dependency edges to respect (cut in this order):
   tunnel → traefik → iam-keycloak/authbox → everything else (OIDC
   depends on keycloak; public routes depend on traefik+tunnel).
7. Tenant isolation preserved: services-vm is NOT docker01/tenant; no
   shared compose stacks or bridges with tenant-prod (estate rule 1).

## Sizing decision (2026-12-17 survey)

- services-vm: **8 vCPU, 20G RAM, 400G disk on rpool** (HDD-zfs, 3.1T
  free; no SSD tier exists — DBs get no regression vs today's NAS HDD
  pool, and services IO splits from backup ingest IO).
- Precondition: shrink build-vm allocation 32G → 8G (it consumes 2.4G
  actual) so PVE allocation accounting has headroom.
- Post-move actual RAM forecast: ~12.5G (existing guests) + ~12–15G
  (services) ≈ 28G of 39G physical — fits without overcommit risk.

## Next action

Docker on the NAS is stuck in start-rollback (two bg shells pending:
sh_282e6192, sh_282ee6d5). When they resolve: verify 64 containers +
publishes diff (task #3). Root cause of the incident is SOLVED (vzdump
snapshot pin destroyed → 28.7G avail); the start is just slow on the
saturated HDD pool.

## Blocked

- NAS docker start: IO-saturated pool; three bg shells will notify.
- services-vm create: waits for NAS incident close + build-vm shrink.

## Log

- 2026-12-16 Forgejo v17 upgrade done; repo reconciled (`20da1fa`)
- 2026-12-16 traefik extra_hosts pin cleared; OIDC fixed; monitoring public paths restored (`44dd5d8`)
- 2026-12-17 07:05 docker died: ix-apps/docker 100% (pool ingest > capacity)
- 2026-12-17 vzdump pruned to newest-2/VM (19.1G) + snapshot pin destroyed (28.7G) → 43.9G free
