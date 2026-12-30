# Edge cutover runbook: NAS -> services01

Companion to `docs/plans/nas-services-migration.md`. Moves, in dependency
order: **tunnel -> traefik (proxy) -> keycloak (iam)**. Every step is
reversible; do one step per window, verify, then proceed.

Target: services01 = 192.168.0.136 (`/opt/stacks/<name>`). Source: NAS
192.168.0.110 (`/mnt/pool_HDD_x2/infra/stacks/stacks/<name>`).

## Step 1 - tunnel (cloudflared)

Same tunnel ID: zero DNS changes. config.yml still points at the NAS
traefik (`<https://192.168.0.110:443>`) until step 2, so routing semantics
do not change in step 1.

```bash
# services01 already staged: /opt/stacks/tunnel/{config.yml,credentials.json(600),docker-compose.yml}
ssh wyatt@192.168.0.136 'cd /opt/stacks/tunnel && sudo docker compose up -d'
# verify: 4 registered connections in the container log
ssh wyatt@192.168.0.136 'sudo docker logs infra-tunnel --tail 20 2>&1 | grep -c Registered'
# stop the NAS copy (brief 502s during re-registration)
ssh truenas_admin@192.168.0.110 'sudo docker stop infra-tunnel'
# verify public names still resolve through the NAS traefik
for h in forgejo auth grafana; do curl -sk -o /dev/null -w "$h %{http_code}\n" <https://$h.wyattau.com/;> done
```

Rollback: `docker start infra-tunnel` on the NAS, stop the services01 copy.

## Step 2 - traefik (proxy stack)

Backends still on the NAS must be reached over the LAN: in
`/opt/stacks/proxy/dynamic.yml` rewrite every `<http://<container>>:<port>`
server URL to `<http://192.168.0.110:<published-port>>` (or the container IP
via `docker network` on the NAS) until that backend moves. Keep the
`keycloak-auth@file` middleware; oauth2-proxy moves with this stack.

Then: stop NAS proxy stack -> start services01 proxy stack -> diff every
public hostname against the baseline table (inventory.sh output).

Rollback: start the NAS proxy stack again; stop services01's.

## Step 3 - keycloak (iam stack)

Postgres data moves in a **stopped window**:

1. `docker compose stop` on the NAS iam stack.
2. rsync the postgres dataset + keycloak data to services01 (checksums).
3. Start on services01; `auth.wyattau.com` must answer 302 again.
4. Update the forgejo OIDC discovery URL only if the hostname changes

   (it does not).

Rollback: restart the NAS stack (data unchanged until step 2 completes).

## Baseline (2026-12-17, via NAS traefik)

forgejo/git/registry/matrix/vault/headscale -> 200 · auth/grafana -> 302 ·
prometheus -> 403 (keycloak gate) · kuma/homepage -> 403 (oauth2 gate).

## Verification kit

- `ops/migration/inventory.sh` (full surface)
- per-hostname curl table (same list as baseline)
- `docker compose ps` per stack on services01
