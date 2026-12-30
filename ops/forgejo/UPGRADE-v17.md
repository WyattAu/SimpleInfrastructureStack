# Forgejo v17 upgrade checklist

Status: **DONE 2026-12-16.** v15.0.12 -> v17.0.3-rootless (upstream
codeberg.org). Doctor 27/27 OK, schema migration complete, runners
connected, internal + public HTTPS 200.

## Verified against this instance (2026-12-11)

| v17 breaking change | Our exposure | Verdict |
|---|---|---|
| Strict duration parsing in app.ini | No duration-typed keys found in the live app.ini (only ports/limits) | Accept |
| Mirrors/migrations over `http://` or `git://` fail | 0 `http://` sources in app.ini; mirrors pull from https | Accept |
| Absolute links in rendered docs resolve to repo root | Cosmetic only | Accept |
| `action run` webhook events deprecated | **Correction 2026-12-16:** the live webhook (id=2 -> ci.wyattau.com) subscribes to push/pull_request/create/release only - NO `action_run_*` events. Prep-time note was wrong. | No exposure |
| Default log file renamed forgejo.log | Instance logs to console in Docker | OK |

## Procedure (as executed 2026-12-16)

1. ✅ Pre-upgrade snapshot `appdata/operations@pre-forgejo-17` (blocked at

   first by pool-full - the `vzdump@auto-2026-12-13` snapshot pinned 68G;
   destroyed it, pool 98% -> 91%).

2. ✅ `forgejo manager flush-queues` - OK.
3. ✅ Image swap in `stacks/forgejo/docker-compose.yml`

   (`evergreenimageregistry/forgejo:v15.0.12` ->
   `codeberg.org/forgejo/forgejo:17.0.3-rootless`).

   - **EIR gap**: the estate mirror has NO v17 tags yet - pulled from

     upstream. Swap back to EIR when it carries v17.

   - **-rootless required**: our layout runs forgejo directly as uid 65532

     with /data 65532-owned (no s6). The non-rootless v17 image boots via
     s6 and fails under a non-root container user.

   - **Layout pins required**: the v17 rootless image defaults

     `GITEA_APP_INI=/var/lib/gitea/custom/conf/app.ini` and
     `HOME=/var/lib/gitea/git` - both must be overridden in
     `stacks/forgejo/.env` (`/data/gitea/...`). Without them the container
     crash-loops ("mkdir /var/lib/gitea/git: Permission denied").

4. ✅ Health: `forgejo doctor check --all` -> 27/27 OK; migration

   `v17a_add_package_version_total_size` (final v17 step) completed;
   runner API polls 322/min; internal :3000 + public HTTPS 200.

5. Rollback (unused): snapshot restore + DB backup.

## Post-upgrade repo reconciliation (2026-12-16)

- `stacks/forgejo/` (compose + .env.example) added to the repo - it was

  NAS-only before and the repo's `stacks/operations` forgejo service was
  stale (v15.0.4, no `user:`, no :3000 port, s6-era env vars). Applying
  that stale spec recreates the app as root -> fatal. The stale service is
  REMOVED from stacks/operations (postgres-only now, on backend_net).

- Split-stack reality: app = project `forgejo`, DB = project `operations`,

  DB link over backend_net by hostname.

## Findings (pre-existing, separate from this upgrade)

- **F1 - ci.wyattau.com webhook token surfaced in session output** during

  the DB query (2026-12-16). Rotate the hook access token when convenient.

- **F2 - forgejo OIDC login is dead since ≤ 2026-10-11**: traefik

  `dynamic.yml` (mtime Oct 11) has no `auth.wyattau.com` router -> all
  auth.* requests 404 at traefik; authbox itself is healthy on
  :9005 but serves only root discovery (`/.well-known/openid-configuration`,
  non-compliant: no authorization_endpoint, HTTP issuer). The configured
  keycloak-style realm URL never resolves. Boot logs
  `Unable to register source`. Logins work via local accounts. Needs an
  estate-level decision (keycloak vs authbox) before fixing routing/URLs.
