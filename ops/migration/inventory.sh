#!/usr/bin/env bash
# NAS services inventory for the R730 migration (plan: docs/plans/nas-services-migration.md)
# Usage: inventory.sh > ops/migration/inventory.md
# Read-only. Run from the repo root; SSH access via the NAS key is assumed.
set -euo pipefail
NAS=${NAS:-truenas_admin@192.168.0.110}
KEY=${KEY:-$HOME/.ssh/id_ed25519_ferro_test}
SSH="ssh -i $KEY $NAS"

echo "# NAS services inventory (generated $(date -u +%Y-%m-%dT%H:%MZ))"
echo
echo "## Compose stacks"
$SSH "sudo docker compose ls 2>/dev/null" | cut -c1-120
echo
echo "## Containers (name / status / networks)"
$SSH "sudo docker ps -a --format '{{.Names}}\t{{.Status}}\t{{.Networks}}'" | cut -c1-120
echo
echo "## Networks"
$SSH "sudo docker network ls --format '{{.Name}}\t{{.Driver}}'" | cut -c1-60
echo
echo "## Publishes (rule-4 diff source)"
$SSH "sudo docker ps --format '{{.Names}}\t{{.Ports}}'" | cut -c1-160
echo
echo "## Stack dirs + tracked status"
STACKS=/mnt/pool_HDD_x2/infra/stacks/stacks
for d in $($SSH "ls $STACKS"); do
  tracked=$([ -f "stacks/$d/docker-compose.yml" ] && echo repo || echo NAS-ONLY)
  env=$($SSH "test -f $STACKS/$d/.env && echo .env || echo no-env")
  printf "%-22s %-10s %s\n" "$d" "$tracked" "$env"
done
echo
echo "## Tunnel hostnames"
$SSH "grep -aE 'hostname:' $STACKS/tunnel/config.yml" | awk '{print \$2}' | sed 's/- //' | tr '\n' ' '
echo
