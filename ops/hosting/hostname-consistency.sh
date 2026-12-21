#!/usr/bin/env bash
# Three-way hostname consistency: tunnel config <-> Cloudflare DNS <-> traefik routers.
# Catches: routed hostname missing DNS (ci.wyattau.com), served hostname with no
# router (the 404 flapping), stale tunnel origins.
# Usage: hostname-consistency.sh [user@host]
set -uo pipefail
H=${1:-wyatt@192.168.0.136}
K=${KEY:-$HOME/.config/opencode/keys/hosting01-deploy-ed25519}
SSH="ssh -o BatchMode=yes -i $K $H"
CF_TOKEN_FILE=$HOME/.config/opencode/keys/cloudflare-wyattau-com
ZONE=wyattau.com

# 1. tunnel hostnames
TUNNEL=$($SSH "sudo grep -a 'hostname:' /opt/stacks/tunnel/config.yml" 2>/dev/null | awk '{print $3}' | sort -u)

# 2. routers: file rules + docker label rules (labels dumped as JSON, parsed locally)
FILE_HOSTS=$($SSH "sudo grep -aoE 'Host\(\`[^\`]+\`\)' /opt/stacks/proxy/dynamic.yml" 2>/dev/null \
  | grep -aoE '[a-z0-9.-]+\.wyattau\.com' | sort -u)
LABEL_JSON=$($SSH "for c in \$(sudo docker ps -q); do sudo docker inspect \$c --format '{{json .Config.Labels}}' 2>/dev/null; echo; done" 2>/dev/null)
LABEL_HOSTS=$(printf '%s\n' "$LABEL_JSON" | python3 -c "
import json, sys
for line in sys.stdin:
    line = line.strip()
    if not line.startswith('{'):
        continue
    try:
        labels = json.loads(line) or {}
    except Exception:
        continue
    for k, v in labels.items():
        if k.startswith('traefik.http.routers.') and isinstance(v, str):
            print(v)
" | grep -aoE 'Host\(`[^`]+`\)' | grep -aoE '[a-z0-9.-]+\.wyattau\.com' | sort -u)
ROUTER_HOSTS=$(printf '%s\n%s\n' "$FILE_HOSTS" "$LABEL_HOSTS" | grep -v '^$' | sort -u)

# 3. DNS records for the zone
T=$(cat "$CF_TOKEN_FILE" 2>/dev/null)
ZID=$(curl -sS -m 15 "https://api.cloudflare.com/client/v4/zones?name=$ZONE" -H "Authorization: Bearer $T" \
  | python3 -c "import json,sys; print(json.load(sys.stdin)['result'][0]['id'])" 2>/dev/null)
DNS=$(for pg in 1 2 3 4; do
  curl -sS -m 20 "https://api.cloudflare.com/client/v4/zones/$ZID/dns_records?per_page=100&page=$pg" \
    -H "Authorization: Bearer $T" \
  | python3 -c "
import json, sys
d = json.load(sys.stdin)
for r in d.get('result') or []:
    print(r['name'])" 2>/dev/null
done | sort -u)

echo "== counts: tunnel=$(printf '%s\n' "$TUNNEL" | wc -l) routers=$(printf '%s\n' "$ROUTER_HOSTS" | wc -l) dns=$(printf '%s\n' "$DNS" | wc -l)"
echo
echo "== tunnel hostnames WITHOUT a traefik router (404/fallback risk):"
comm -23 <(printf '%s\n' "$TUNNEL") <(printf '%s\n' "$ROUTER_HOSTS") | head -20
echo
echo "== tunnel hostnames WITHOUT a DNS record (unreachable publicly):"
comm -23 <(printf '%s\n' "$TUNNEL") <(printf '%s\n' "$DNS") | head -20
echo
echo "== DNS records with NO tunnel hostname (served by someone else / stale):"
comm -13 <(printf '%s\n' "$TUNNEL") <(printf '%s\n' "$DNS") | grep -vE '^(www\.|mail\.|_|ftp\.)' | head -20
