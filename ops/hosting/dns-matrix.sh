#!/usr/bin/env bash
# DNS resolution matrix: resolve critical names FROM every host.
# The recurring per-netns DNS failures are invisible from outside - this
# checks each machine's own view.
set -uo pipefail
K=${KEY:-$HOME/.config/opencode/keys/hosting01-deploy-ed25519}
NAS_K=$HOME/.ssh/id_ed25519_ferro_test
NAMES="forgejo.wyattau.com auth.wyattau.com ferro.wyattau.com ghcr.io"

declare -A HOSTS=(
  [workstation]=""
  [services01]="wyatt@192.168.0.136"
  [hosting01]="root@192.168.0.120"
  [docker01]="wyatt@192.168.0.127"
  [docker02]="wyatt@192.168.0.129"
  [nas]="truenas_admin@192.168.0.110"
  [m710q]="wyatt@192.168.1.191"
)

fails=0
for h in "${!HOSTS[@]}"; do
  addr=${HOSTS[$h]}
  if [ -n "$addr" ]; then
    key=$([ "$h" = nas ] && echo "$NAS_K" || echo "$K")
    if ! timeout 10 ssh -o BatchMode=yes -o ConnectTimeout=6 -i "$key" "$addr" true 2>/dev/null; then
      printf 'DOWN  %-12s (unreachable - not a DNS verdict)\n' "$h"
      continue
    fi
  fi
  for n in $NAMES; do
    if [ -z "$addr" ]; then
      res=$(getent hosts "$n" 2>/dev/null | head -1 | awk '{print $1}')
    elif [ "$h" = nas ]; then
      res=$(timeout 15 ssh -o BatchMode=yes -o ConnectTimeout=6 -i "$NAS_K" "$addr" "getent hosts $n 2>/dev/null | head -1 | awk '{print \$1}'" 2>/dev/null)
    else
      res=$(timeout 15 ssh -o BatchMode=yes -o ConnectTimeout=6 -i "$K" "$addr" "getent hosts $n 2>/dev/null | head -1 | awk '{print \$1}'" 2>/dev/null)
    fi
    if [ -z "$res" ]; then
      printf 'FAIL  %-12s %s\n' "$h" "$n"
      fails=$((fails+1))
    fi
  done
  printf 'done  %s\n' "$h"
done
echo "failures: $fails"
