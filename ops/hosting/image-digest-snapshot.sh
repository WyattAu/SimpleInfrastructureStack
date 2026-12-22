#!/usr/bin/env bash
# Snapshot the running image digests (services01) for drift comparison.
# Diff today's output against the previous file in ops/hosting/state/.
set -uo pipefail
H=${1:-wyatt@192.168.0.136}
K=${KEY:-$HOME/.config/opencode/keys/hosting01-deploy-ed25519}
REPO=${ESTATE_REPO:-$HOME/dev/src/github.com/WyattAu/SimpleInfrastructureStack}
OUT=$REPO/ops/hosting/state/services01-image-digests-$(date -u +%Y-%m-%d).txt
ssh -o BatchMode=yes -i "$K" "$H" "sudo bash -s" <<'REMOTE' | grep -av '^$' > "$OUT"
docker ps --format '{{.Image}}' | sort -u | while read img; do
  dg=$(docker inspect --format '{{index .RepoDigests 0}}' "$img" 2>/dev/null)
  echo "$img $dg"
done
REMOTE
prev=$(ls -t "$REPO"/ops/hosting/state/services01-image-digests-*.txt 2>/dev/null | sed -n '2p')
echo "wrote $OUT ($(wc -l < "$OUT") images)"
if [ -n "$prev" ]; then
  echo "== drift vs $(basename "$prev"):"
  diff "$prev" "$OUT" | grep -aE '^[<>]' | head -20 || true
else
  echo "(no previous snapshot)"
fi
