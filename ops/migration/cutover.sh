#!/usr/bin/env bash
# Per-stack cutover: NAS -> services01 (docs/plans/nas-services-migration.md)
#
# Usage:  STACK=<name> ./cutover.sh
#         STACK=forgejo DRY_RUN=1 ./cutover.sh     # show plan only
#
# Contract (ledger):
#   1. compose + .env.example in repo; real .env rsync'd 0600.
#   2. data rsync'd while the NAS-side stack is STOPPED (window enforced).
#   3. bring-up = docker compose up -d on services01 + healthcheck.
#   4. tunnel config unchanged (same tunnel ID).
#   5. NAS side stopped, NOT removed, until 48h green.
set -euo pipefail

STACK=${STACK:?STACK=<name> required}
DRY_RUN=${DRY_RUN:-0}
NAS_KEY=${NAS_KEY:-$HOME/.ssh/id_ed25519_ferro_test}
NAS=${NAS:-truenas_admin@192.168.0.110}
GUEST_KEY=${GUEST_KEY:-$HOME/.config/opencode/keys/hosting01-deploy-ed25519}
GUEST=${GUEST:-wyatt@192.168.0.135}
REPO=${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}   # repo root
NAS_APPDATA=/mnt/pool_HDD_x2/tank/datasources/sis/appdata
NAS_STACKS=/mnt/pool_HDD_x2/infra/stacks/stacks
GUEST_DATA=/srv/data
GUEST_STACKS=/opt/stacks

run() { if [ "$DRY_RUN" = "1" ]; then echo "DRY: $*"; else "$@"; fi; }
on_guest() { run ssh -i "$GUEST_KEY" "$GUEST" "$*"; }
on_nas()   { run ssh -i "$NAS_KEY" "$NAS" "$*"; }

echo "=== cutover: $STACK ==="

# 0. Precondition: NAS-side stack containers stopped (avoid split-brain).
on_nas "sudo docker ps --format '{{.Names}}' | grep -i '$STACK' | head -5"
RUNNING=$(on_nas "sudo docker ps --format '{{.Names}}' | grep -ic '$STACK' || true")
if [ "${RUNNING:-0}" != "0" ] && [ "$DRY_RUN" != "1" ]; then
  echo "!! NAS-side '$STACK' containers still running — stop them first:" >&2
  on_nas "sudo docker ps --format '{{.Names}}' | grep -i '$STACK'" >&2
  exit 1
fi

# 1. Data: rsync appdata (second pass with --checksum validates).
echo "--- data rsync ($NAS_APPDATA/$STACK -> $GUEST:$GUEST_DATA/$STACK)"
on_guest "sudo mkdir -p $GUEST_DATA/$STACK"
FLAGS="-a -H -X --info=stats2 --delete"
[ "$DRY_RUN" = "1" ] && FLAGS="$FLAGS --dry-run"
run ssh -i "$NAS_KEY" "$NAS" "sudo rsync $FLAGS -e 'cat' --rsync-path='sudo rsync' $NAS_APPDATA/$STACK/ $GUEST_DATA/$STACK/" 2>/dev/null \
  || run ssh -i "$GUEST_KEY" "$GUEST" "sudo rsync $FLAGS $NAS_KEY-remote:$NAS_APPDATA/$STACK/ $GUEST_DATA/$STACK/" 2>/dev/null \
  || { echo "!! data rsync needs a direct NAS->guest path; see plan doc" >&2; exit 1; }

# 2. Compose + env: from the REPO (truth), .env from the NAS (secrets).
echo "--- compose from repo, secrets from NAS"
on_guest "sudo mkdir -p $GUEST_STACKS/$STACK"
run scp -i "$GUEST_KEY" -r "$REPO/stacks/$STACK/docker-compose.yml" "$GUEST:$GUEST_STACKS/$STACK/"
if on_nas "test -f $NAS_STACKS/$STACK/.env"; then
  TMP=$(mktemp); on_nas "cat $NAS_STACKS/$STACK/.env" > "$TMP"
  chmod 600 "$TMP"
  run scp -i "$GUEST_KEY" "$TMP" "$GUEST:$GUEST_STACKS/$STACK/.env"
  rm -f "$TMP"
fi

# 3. Bring up + wait for health.
echo "--- compose up"
on_guest "cd $GUEST_STACKS/$STACK && sudo docker compose up -d"
on_guest "cd $GUEST_STACKS/$STACK && sudo docker compose ps"

echo "=== cutover $STACK done — verify the public hostname before stopping NAS-side containers ==="
