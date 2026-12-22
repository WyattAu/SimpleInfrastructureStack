#!/usr/bin/env bash
# Anonymous-volume shadowing audit (immich/matrix lesson, 2026-12-21/22).
# An image VOLUME path mounted as an anonymous volume can shadow a bind mount
# of a parent dir - the bind then appears empty and the app "loses" its data.
# Flags containers where an anonymous volume (64-hex name) Destination is a
# descendant of another mount's Destination.
# Usage: volume-shadow-audit.sh [user@host]
set -uo pipefail
H=${1:-wyatt@192.168.0.136}
K=${KEY:-$HOME/.config/opencode/keys/hosting01-deploy-ed25519}
ssh -o BatchMode=yes -i "$K" "$H" 'sudo bash -s' <<'REMOTE'
bad=0
for c in $(docker ps -aq); do
  name=$(docker inspect "$c" --format '{{.Name}}')
  docker inspect "$c" --format '{{range .Mounts}}{{.Type}}|{{.Name}}|{{.Destination}}{{println}}{{end}}' 2>/dev/null \
  | awk -F'|' -v name="$name" '
    { dest[n++]=$3; anon[n-1]=($1=="volume" && $2 ~ /^[0-9a-f]{64}$/) }
    END {
      for (i=0;i<n;i++) for (j=0;j<n;j++)
        if (i!=j && anon[i] && index(dest[i], dest[j])==1 && dest[i]!=dest[j])
          { printf "SHADOW %s: anon %s under bind %s\n", name, dest[i], dest[j]; }
    }'
done | grep -av '^$' | sort -u | head -20
echo "audit done"
REMOTE
