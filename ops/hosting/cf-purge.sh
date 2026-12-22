#!/usr/bin/env bash
# cf-purge.sh <url>... - purge specific URLs from Cloudflare's cache.
# Run after any deploy that changes a path (a cached 404 hid a fix for hours
# on 2026-12-22). Zone token: ~/.config/opencode/keys/cloudflare-wyattau-com.
set -euo pipefail
TOKEN=$(cat "$HOME/.config/opencode/keys/cloudflare-wyattau-com")
ZONE_ID=55ec52794cd169def38cb5ca2cad3481
[ $# -ge 1 ] || { echo "usage: cf-purge.sh <url>..." >&2; exit 1; }
files=$(printf '"%s",' "$@"); files="[${files%,}]"
curl -sS -m 15 -X POST "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/purge_cache" \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  --data "{\"files\":$files}" \
  | python3 -c "import json,sys; d=json.load(sys.stdin); print('purged:' if d.get('success') else 'FAILED:', d.get('errors') or 'ok')"
