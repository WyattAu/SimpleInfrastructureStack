#!/bin/bash
# tenant-edge.sh — wire a provisioned tenant into the public edge.
#
# Usage (from the workstation, which holds the NAS ssh key + the CF dns token):
#   ./ops/tenant-edge.sh <tenant> <fqdn> [port]
#   ./ops/tenant-edge.sh ferro files.customer.example 18080
#
# What it does:
#   1. SAFETY INTERLOCK: refuses unless the tenant's ferro has
#      FERRO_OIDC_ISSUER set (checked on the tenant VM via the qemu agent).
#      An auth-less tenant must NEVER get a public route.
#   2. Adds the traefik dynamic route on the NAS
#      (Host(<fqdn>) -> http://<docker01>:<port>).
#   3. Adds the cloudflared ingress entry (fqdn -> the same target).
#   4. Creates the Cloudflare DNS record (CNAME fqdn -> the tunnel).
#   5. Restarts proxy-traefik + infra-tunnel, then verifies
#      https://<fqdn>/healthz end-to-end.
#
# Prereqs: ssh keys (NAS truenas_admin + hosting01 root), the CF
# dns-token at ~/.config/opencode/keys/cloudflare-dns-token, the tenant
# provisioned on docker01 with its OIDC issuer configured (the customer
# supplies their identity provider — BYO-OIDC by design).
set -euo pipefail

TENANT="${1:?usage: tenant-edge.sh <tenant> <fqdn> [port]}"
FQDN="${2:?usage: tenant-edge.sh <tenant> <fqdn> [port]}"
PORT="${3:-18080}"
DOCKER01=192.168.0.127
NAS=192.168.0.110
NAS_KEY=~/.ssh/id_ed25519_ferro_test
HOST01_KEY=~/.config/opencode/keys/hosting01-deploy-ed25519
CF_TOKEN_FILE=~/.config/opencode/keys/cloudflare-dns-token
TUNNEL_ID_FILE=/mnt/pool_HDD_x2/infra/stacks/stacks/tunnel/credentials.json
NTFY_TOPIC=https://ntfy.sh/"$(cat "$HOME/.config/opencode/keys/ntfy-topic" 2>/dev/null)"

sshn() { ssh -o StrictHostKeyChecking=no -o BatchMode=yes -o IdentitiesOnly=yes -i "$NAS_KEY" "truenas_admin@$NAS" "$@"; }

echo "== 1. Safety interlock: the tenant must have an OIDC issuer"
OIDC=$(ssh -o StrictHostKeyChecking=no -o BatchMode=yes -o IdentitiesOnly=yes \
  -i "$HOST01_KEY" "root@192.168.0.120" \
  "qm guest exec 110 --timeout 30 -- /bin/bash -c 'cd /srv/tenants/$TENANT && ./compose.sh config 2>/dev/null | grep -E \"FERRO_OIDC_ISSUER\" | head -1' 2>/dev/null | python3 -c \"import json,sys; d=json.load(sys.stdin); out=d.get('out-data',''); print(out.split(':')[-1].strip() if out else '')\"" | tr -d '"')
if [ -z "$OIDC" ]; then
  echo "REFUSED: tenant '$TENANT' has no FERRO_OIDC_ISSUER — wire the customer's"
  echo "identity provider first (their OIDC issuer + client id/secret into"
  echo "/srv/tenants/$TENANT/.env, then ./compose.sh up -d). An auth-less"
  echo "tenant never gets a public route."
  exit 1
fi
echo "   issuer present: $OIDC"

echo "== 2. traefik dynamic route on the NAS"
sshn "sudo python3 - <<'PYEOF'
import yaml
p = '/mnt/pool_HDD_x2/infra/stacks/stacks/proxy/config/dynamic.yml'
d = yaml.safe_load(open(p))
http = d.setdefault('http', {})
routers = http.setdefault('routers', {})
services = http.setdefault('services', {})
name = '$TENANT-$PORT'
if name not in routers:
    routers[name] = {
        'rule': f'Host(\`$FQDN\`)',
        'service': name,
        'entryPoints': ['websecure'],
        'tls': {},
    }
    services[name] = {'loadBalancer': {'servers': [{'url': 'http://192.168.0.127:$PORT'}]}}
    yaml.safe_dump(d, open(p, 'w'), sort_keys=False)
    print('route added:', name)
else:
    print('route exists:', name)
PYEOF
sudo docker restart proxy-traefik >/dev/null && echo '   traefik reloaded'"

echo "== 3. cloudflared ingress entry on the NAS"
sshn "sudo python3 - <<'PYEOF'
import yaml
p = '/mnt/pool_HDD_x2/infra/stacks/stacks/tunnel/config.yml'
d = yaml.safe_load(open(p))
ingress = d.setdefault('ingress', [])
if not any(i.get('hostname') == '$FQDN' for i in ingress if isinstance(i, dict)):
    # the catch-all must stay last
    tail = [i for i in ingress if isinstance(i, dict) and 'service' in i and 'hostname' not in i]
    head = [i for i in ingress if isinstance(i, dict) and 'hostname' in i]
    entry = {'hostname': '$FQDN', 'service': 'http://192.168.0.127:$PORT'}
    d['ingress'] = head + [entry] + tail
    yaml.safe_dump(d, open(p, 'w'), sort_keys=False)
    print('ingress added:', '$FQDN')
else:
    print('ingress exists')
PYEOF
sudo docker restart infra-tunnel >/dev/null && echo '   tunnel reloaded'"

echo "== 4. Cloudflare DNS record"
TID=$(sshn "sudo python3 -c \"import json; print(json.load(open('$TUNNEL_ID_FILE'))['TunnelID'])\"")
CF=$(cat "$CF_TOKEN_FILE")
ZONE=$(curl -s -H "Authorization: Bearer $CF" "https://api.cloudflare.com/client/v4/zones?name=wyattau.com" | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"][0]["id"])')
EXISTING=$(curl -s -H "Authorization: Bearer $CF" "https://api.cloudflare.com/client/v4/zones/$ZONE/dns_records?name=$FQDN" | python3 -c 'import json,sys; r=json.load(sys.stdin).get("result",[]); print(r[0]["id"] if r else "")')
if [ -z "$EXISTING" ]; then
  curl -s -X POST -H "Authorization: Bearer $CF" -H "Content-Type: application/json" \
    -d "{\"type\":\"CNAME\",\"name\":\"$FQDN\",\"content\":\"$TID.cfargotunnel.com\",\"proxied\":true}" \
    "https://api.cloudflare.com/client/v4/zones/$ZONE/dns_records" \
    | python3 -c 'import json,sys; d=json.load(sys.stdin); print("   DNS created:", d.get("success"))'
else
  echo "   DNS record exists"
fi

echo "== 5. End-to-end verify"
sleep 20
CODE=$(curl -sk -m 20 -o /dev/null -w '%{http_code}' "https://$FQDN/healthz" || echo 000)
echo "   https://$FQDN/healthz -> $CODE (200 = ferro healthy; 401 = ferro auth — both prove the route)"
CODE=$(curl -sk -m 20 -o /dev/null -w '%{http_code}' "https://$FQDN/" || echo 000)
echo "   https://$FQDN/ -> $CODE (401 = OIDC gate active — correct for an authed tenant)"
curl -s -m 10 -H 'Title: tenant edge wired' \
  -d "Tenant $TENANT wired to https://$FQDN (port $PORT). OIDC issuer verified present before wiring." \
  "$NTFY_TOPIC" >/dev/null
echo "== done"
