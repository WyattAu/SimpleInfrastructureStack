#!/usr/bin/env bash
# Estate smoke suite: assert the stable shape of every migrated stack.
# One row per expectation: <container> <host:port to probe> <public hostname> <expected code>.
# Run any time; exit 1 on the first broken assertion (all are reported).
set -uo pipefail
G=${GUEST:-wyatt@192.168.0.136}
K=${KEY:-$HOME/.config/opencode/keys/hosting01-deploy-ed25519}
SSH="ssh -o BatchMode=yes -i $K $G"

fails=0
assert_container() { # name
  $SSH "sudo docker ps --format '{{.Names}}'" 2>/dev/null | grep -qx "$1" \
    && echo "ok    container $1" || { echo "FAIL  container $1"; fails=$((fails+1)); }
}
assert_http() { # url expected
  c=$(timeout 12 curl -sk -m 10 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null)
  [ "$c" = "$2" ] && echo "ok    $1 -> $c" || { echo "FAIL  $1 -> $c (want $2)"; fails=$((fails+1)); }
}

for c in operations-forgejo operations-postgres-forgejo proxy-traefik infra-tunnel ferro-server \
         iam-keycloak erpnext-backend storage-ocis vaultwarden-server headscale-server photos-server; do
  assert_container "$c"
done

assert_http https://forgejo.wyattau.com/user/login 200
assert_http https://git.wyattau.com/user/login 200
assert_http https://auth.wyattau.com/ 302
assert_http https://grafana.wyattau.com/ 302
assert_http https://vault.wyattau.com/ 200
assert_http https://headscale.wyattau.com/ 200
assert_http https://erp.wyattau.com/ 200
assert_http https://office.wyattau.com/ 200
assert_http https://photos.wyattau.com/ 200
assert_http https://ferro.wyattau.com/healthz 200
assert_http https://prometheus.wyattau.com/ 403
assert_http https://homepage.wyattau.com/ 403

echo "smoke failures: $fails"
[ "$fails" -eq 0 ]
