# Forgejo v17 upgrade checklist

Status: PREPARED 2026-12-11. Current: v15.0.12 (LTS). Target: v17 latest patch.
Upgrade path 15 -> 17 direct is supported (schema migrations run on first start).

## Verified against this instance (2026-12-11)

| v17 breaking change | Our exposure | Verdict |
|---|---|---|
| Strict duration parsing in app.ini | No duration-typed keys found in the live app.ini (only ports/limits) | Re-verify at upgrade (`forgejo manager flush-queues` output shows config errors) |
| Mirrors/migrations over `http://` or `git://` fail | 0 `http://` sources in app.ini; mirrors pull from github over https | OK |
| Absolute links in rendered docs resolve to repo root | Cosmetic only | Accept |
| `action run` webhook events deprecated | 1 webhook -> `ci.wyattau.com` subscribed to `action_run_failure/recover/success` | MIGRATE to workflow run events; verify the CI receiver accepts the new payload (`action` key and `X-*-Event` headers changed) |
| Default log file renamed forgejo.log | Instance logs to console in Docker | OK |

## Procedure (maintenance window)

1. Cold backup: the nightly restic run already covers the forgejo DB + data.
   Additionally snapshot the docker appdata dataset:
   `zfs snapshot pool_HDD_x2/tank/datasources/sis/appdata/operations@pre-forgejo-17`
2. Flush queues (serialized data is not backward compatible):
   `docker exec operations-forgejo forgejo manager flush-queues --config /data/gitea/conf/app.ini --timeout 5m`
   (rerun with a larger timeout if it times out)
3. Point the compose image at the v17 tag, `docker compose up -d`.
4. Health: `forgejo doctor check --all` inside the container; then manually verify:
   web UI login, a repo page, the mirrors cron log, runner heartbeats (4 runners).
5. Rollback = restore the snapshot + DB backup (the binary alone cannot roll back
   after the schema migration).

## Post-upgrade cleanups (optional, saves space)

See the v17 upgrade guide: delete per-repo `pulls/` patches, per-repo `hooks/`
and `description` files once v16+ is running.

## Gate

The 15.0.12 soak ends 2026-12-16; do not upgrade before then.
