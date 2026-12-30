# Edge boundary: what may leave the estate

Status: decided 2026-12-21. Applies to any proposal to run an estate
service on Cloudflare Workers, Supabase, Hyperdrive or similar.

## Rule

**Portable compute may go to the edge; state stays sovereign.**

A Worker may authenticate, validate and forward. It must never become the
authority for identity, data, backups or deployments.

## Classification

| Asset | Where it lives now | Edge fit | Decision |
|---|---|---|---|
| Stateless HTTP surface (redirects, well-knowns, security headers) | CF Worker routes on wyattau.com | Native | Workers (already the pattern) |
| Webhook receiver | `deploy-agent` systemd service on services01 + dormant CF Worker `deploy-receiver` | **Live** - agent validates GitHub HMAC itself (no docker.sock/SOPS anywhere); Worker is an optional edge filter | Leave until redesigned deliberately |
| WASM modules (ferro workers, wasm-lane crates) | ferro + wasm32 CI builds | **Best fit** - WASM is first-class on Workers | Edge-deploy when stateless |
| In-memory DBs (redis/valkey, SQLite WAL) | docker01 sccache-redis, erpnext/taiga redis, embedded SQLite (ferro, memory-kit) | No Supabase equivalent; edge needs are KV/Durable Objects | Keep in the estate |
| Postgres (all instances) | services01 (forgejo, keycloak, taiga, ERPNext mariadb...) | Hyperdrive only if a managed DB is accepted | Keep self-hosted |
| `pgrust` / `pgrust-fork` (Rust Postgres) | estate crates | Contradicts Supabase's premise | Strategic dogfood bet; no Supabase while it is |
| Identity/secrets (keycloak, vaultwarden) | services01 | Never | Never |
| Storage (ferro/ocis) | services01 | No (stateful) | Never for Primary; edge for public assets only |

## Why not Supabase (default)

- Custody: estate data (git repos, identity, ERP, tenant data) would leave

  the estate; no policy currently allows that.

- It duplicates what the estate is actively building: `pgrust`,

  `memory-kit`, `redis-kit`, `sql-kit`, `ferro`.

- WAN dependence: LAN clients would lose services on an uplink outage,

  which the self-hosted platform survives.

- Revisit only per-app, with explicit custody acceptance, and only for

  non-sensitive, low-traffic data.

## Why not Hyperdrive (yet)

Hyperdrive pools and caches Workers->Postgres connections. It does not
remove the edge->tunnel->estate round trip, and its TTL read cache is wrong
for auth/ERP/repo metadata. Use it only for a read-only replica API or if
Supabase is ever adopted.

`~/.config/opencode/keys/cloudflare-hyperdrive-token` stays unused until
then.

## Preferred edge->estate shape

```text
Worker (public, stateless)
  -> <https://api.wyattau.com> (authenticated API on services01)
     -> Postgres / redis / ferro
```

Auth, validation, rate limiting and audit live in the estate API, not in
the Worker.

## Consequences for the current platform

- services01 (VM 165) is the services authority; the NAS is storage-only

  (see `docs/plans/nas-services-migration.md`).

- The tunnel (4efe9873) runs only on services01. Any second cloudflared

  with the same tunnel credentials is an incident (it caused days of
  flapping - `pgrep -af cloudflared` on every host).
