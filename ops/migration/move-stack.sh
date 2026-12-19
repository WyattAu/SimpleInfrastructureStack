#!/usr/bin/env bash
# move-stack.sh <stack> [<stack>...] — NAS -> services01 per stack.
# Plan: docs/plans/nas-services-migration.md (task 10 recipe).
# Runs from the workstation. Idempotent: re-running recopies and re-ups.
set -uo pipefail
NAS=${NAS:-truenas_admin@192.168.0.110}
NAS_KEY=${NAS_KEY:-$HOME/.ssh/id_ed25519_ferro_test}
GUEST=${GUEST:-wyatt@192.168.0.136}
GUEST_KEY=${GUEST_KEY:-$HOME/.config/opencode/keys/hosting01-deploy-ed25519}
REPO=${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}
APPDATA=/mnt/pool_HDD_x2/tank/datasources/sis/appdata
STACKS=/mnt/pool_HDD_x2/infra/stacks/stacks
COPY_TIMEOUT=${COPY_TIMEOUT:-2400}   # 40 min per data copy; a hung HDD stream must not block the batch
nas()   { timeout 120 ssh -i "$NAS_KEY" "$NAS" "$@"; }
guest() { timeout 120 ssh -o BatchMode=yes -i "$GUEST_KEY" "$GUEST" "$@"; }

for S in "$@"; do
  echo "=== $S ==="
  # 1. stage repo config (compose + any config dirs) on the guest
  guest "sudo mkdir -p /opt/stacks/$S && sudo chown wyatt:wyatt /opt/stacks/$S"
  ( cd "$REPO/stacks/$S" 2>/dev/null && tar -c . | guest "tar -x -C /opt/stacks/$S" ) \
    || echo "  (no repo dir for $S)"
  # 2. secrets: NAS .env -> guest, path fixed
  if nas "test -f $STACKS/$S/.env"; then
    nas "sudo cat $STACKS/$S/.env" | guest "umask 077 && cat > /opt/stacks/$S/.env && sed -i \"s|^DATA_BASE_PATH=.*|DATA_BASE_PATH=/opt/stacks|\" /opt/stacks/$S/.env"
  fi
  # 3. data (preserved ownership via sudo extract); bounded so a hung HDD
  #    stream fails the stack instead of the batch
  timeout $COPY_TIMEOUT bash -c "ssh -i $NAS_KEY $NAS 'sudo tar -c -C $APPDATA $S' 2>/dev/null | ssh -o BatchMode=yes -i $GUEST_KEY $GUEST 'sudo tar -x -C /opt/stacks'"; RC=$?
  [ $RC -ne 0 ] && { echo "  DATA COPY rc=$RC (timeout/hung stream?) — re-run later"; continue; }
  # 4. ownership = the stack's top dir owner on the NAS
  UIDGID=$(nas "sudo stat -c '%u:%g' $APPDATA/$S" 2>/dev/null)
  [ -n "$UIDGID" ] && guest "sudo chown -R $UIDGID /opt/stacks/$S" && echo "  owner $UIDGID"
  # 5. start
  guest "cd /opt/stacks/$S && sudo docker compose up -d 2>&1 | grep -acE 'Started|Running' | xargs echo '  services started:'"
done
