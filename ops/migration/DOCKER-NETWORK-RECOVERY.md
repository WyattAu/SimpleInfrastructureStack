# Docker network-state recovery (services01 / NAS)

Recurring symptom class seen 2026-12-14..21: containers that are "Up" but
unreachable (dead veth), embedded-DNS failures inside one netns, port
publishes silently absent, traefik routers missing for correctly labelled
containers.

## Escalation ladder (stop at first that works)

1. **Restart traefik** (re-lists docker containers; fixes missing routers):

   `docker restart proxy-traefik`

2. **Recreate the sick container** (`compose up -d --force-recreate --no-deps <svc>`);

   keeps its data (bind mounts).

3. **Reconnect a dead endpoint**: `docker network connect <net> <container>`

   (works when the network sandbox is intact but the endpoint is gone).

4. **Full daemon cycle with network-DB wipe** (last resort, ~3-5 min outage):

   ```bash
   systemctl stop docker.socket docker
   rm -f /var/lib/docker/network/files/local-kv.db
   systemctl start docker
   ```

   WARNING: this also deletes custom networks and leaves containers exited.

## After a network-DB wipe (mandatory steps)

1. Recreate external networks declared in composes:

   `grep -rh -B1 'external: true' /opt/stacks/*/docker-compose.yml`
   -> currently: backend_net data_net erpnext_default traefik_net
   `docker network create <name>` (plain bridge; static IP pins are banned)

2. Restore stacks: run `restore-stacks.sh` (below), then
3. Bring up remaining services per stack and verify the public surface:

   forgejo/git/registry 200 · auth/grafana 302 · vault/headscale 200 ·
   homepage/prometheus 403 (gates).

4. Restart traefik once more; re-check any 404 (router event miss).

## restore-stacks.sh

```bash
#!/bin/bash
for d in /opt/stacks/*/; do
  [ -f "$d/docker-compose.yml" ] || continue
  cd "$d" || continue
  echo "=== $d"
  docker compose up -d --no-deps 2>&1 | grep -acE 'Started|Running' | xargs echo "  up:"
done
echo "=== DONE"
```

(mirror for the NAS: iterate /mnt/pool_HDD_x2/infra/stacks/stacks/*/)

## Prevention notes

- Keep composes free of static IP pins; declare real publishes (a manual

  `docker port` publish is lost on every daemon restart).

- Host OOM protection: hookscript sets qemu oom_score_adj=-500 post-start.
- After any prune of vzdump archives: destroy stale `vzdump@auto-*` snapshots.
