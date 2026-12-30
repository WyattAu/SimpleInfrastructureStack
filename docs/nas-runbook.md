# NAS runbook (truenas, 192.168.0.110)

*Status: living document. Every command here was run or observed on 2026-12-21 unless marked TODO. Fill TODOs from the real console, never from memory.*

## Access

```bash
ping -c1 -W1 192.168.0.110                                  # host up?
ssh -i ~/.ssh/id_ed25519_ferro_test truenas_admin@192.168.0.110
```

If ping answers but SSH says "Permission denied", the key or the user changed during a migration: ask the owner, do not retry with other keys.

## Health checks, in order

1. **Host**: ping + SSH (above).
2. **Forgejo**: `curl -s <http://192.168.0.110:3000/> | head -c 200`
   - a normal Forgejo page: the instance is configured;
   - `<title>Installation - Forgejo` means the config/database is NOT in place (a migration in progress). Nothing can be pushed; do not push, do not recreate repos.
3. **Pool**: on the NAS, `zfs list` and `df -h`. Treat 80% as the alert line, 95% as the danger line (ZFS slop hides the last few percents).
4. **Docker apps**: `docker ps` on the NAS; a container stuck in `Restarting` or a daemon in `activating` is a real incident, not a blip.

## Known failure modes and the lever for each

| Symptom | Likely cause | Lever |
|---|---|---|
| Forgejo serves the Installation page | config/DB missing after a migration | restore the config/database; never re-run the installer blind |
| Pool at 100%, services dying | a regenerable cache grew (repo-archive hit 204.7G once) | purge the cache, then bound it (archive_cleanup cron, quota, 80% alert) |
| Docker daemon wedged in `activating` | containerd/state recovery, not another restart | console-level recovery; a plain restart was observed to make it worse |
| Containers `Restarting` for an hour | upstream dependency dead (DB, network state) | fix the dependency; a daemon restart rebuilds network state but bounces everything |
| Public hostname inconsistent, LAN fine | two tunnel connectors flapping | remove the stale connector; debug the app against the LAN endpoint only |

## Rules

- The LAN endpoint is the reference. Anything that disagrees with it is an edge problem until proven otherwise.
- A cache that can fill the disk is a bug even when every byte is regenerable.
- Do not mass-stop processes on the workstation to quiet work (SIGSTOP by nice class once froze the whole desktop); use `ionice -c3` instead.
- Monitoring: the workstation's hourly `sys-check` is the gate that alerts via Telegram.

## TODO (needs the owner at the console)

- [ ] The full service inventory (what runs where on this host).
- [ ] Where the Forgejo config and database actually live, and the restore command.
- [ ] The pool -> dataset layout and quotas.

## services01 (192.168.0.136): forgejo + monitoring

Verified 2026-12-22. Forgejo runs as `operations-forgejo` (plus
`operations-postgres-forgejo`); its data is at `/opt/stacks/operations/forgejo`
on the host, mounted as `/data` in the container. The monitoring stack is
`/opt/stacks/monitoring` (victoriametrics, vmalert, alertmanager, grafana,
node-exporter, cadvisor).

- `archive_cleanup` is ENABLED in the forgejo app.ini (`@midnight`, 720h

  retention), so the repo-archive cache that once filled the pool is bounded.

- node-exporter excludes `/data` by configuration, so the forge data disk is

  measured by a textfile metric instead: `ops/monitoring/forge-data-metric.sh`
  (installed at `~/bin` on services01, cron every 10 minutes) writes
  `forge_data_disk_used_ratio` and `forge_data_disk_avail_bytes` into
  `/opt/stacks/monitoring/textfile-collector/forge_data.prom`.

- vmalert rule `ForgeDataDiskUsage` fires above 80% (`alert_rules.yml`).
- Gotcha: replacing a bind-mounted file (e.g. `install`) leaves the container

  on the old inode; write in place (`cat > file`) or restart the container.
