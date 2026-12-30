#!/usr/bin/env bash
# Forge repo existence reconciliation (maison-730 lesson, 2026-12-22).
# Compares forgejo's DB repo list against the bare repos on disk, both ways.
# A repo in the DB without disk data (or vice versa) is an incident.
# Usage: forge-repo-reconcile.sh [user@host]
set -uo pipefail
H=${1:-wyatt@192.168.0.136}
K=${KEY:-$HOME/.config/opencode/keys/hosting01-deploy-ed25519}
SSH="ssh -o BatchMode=yes -i $K $H"
FORGE_DIR=/opt/stacks/operations/forgejo

db_list=$($SSH "sudo docker exec operations-postgres-forgejo psql -U forgejo -d forgejo -t -A -c \"SELECT lower(owner_name) || '/' || lower_name FROM repository;\"" 2>/dev/null | sort -u)
disk_list=$($SSH "sudo find $FORGE_DIR/git/repositories -maxdepth 2 -name '*.git' -type d" 2>/dev/null \
  | sed "s|.*/repositories/||; s|\.git$||" | tr 'A-Z' 'a-z' | sort -u)

missing_disk=$(comm -23 <(printf '%s\n' "$db_list") <(printf '%s\n' "$disk_list"))
orphan_disk=$(comm -13 <(printf '%s\n' "$db_list") <(printf '%s\n' "$disk_list"))

echo "== repos: db=$(printf '%s\n' "$db_list" | wc -l) disk=$(printf '%s\n' "$disk_list" | wc -l)"
if [ -n "$missing_disk" ]; then
  echo "== IN DB BUT NOT ON DISK (data loss risk):"
  printf '%s\n' "$missing_disk" | head -10
fi
if [ -n "$orphan_disk" ]; then
  echo "== ON DISK BUT NOT IN DB (orphans, recoverable via re-import):"
  printf '%s\n' "$orphan_disk" | head -10
fi
[ -z "$missing_disk$orphan_disk" ] && echo "== CONSISTENT"

# --- third source: the operator's local clones (catches repos that
# vanished from BOTH db and disk - invisible to the comparison above;
# estate-security lesson, 2026-12-28) ---
CLONES_DIR=${CLONES_DIR:-$HOME/dev/src/git.wyattau.com}
if [ -d "$CLONES_DIR" ]; then
  clone_list=$(ls -d "$CLONES_DIR"/*/* 2>/dev/null | sed "s|$CLONES_DIR/||" | sort -u)
  server_list=$(printf '%s\n' "$db_list" | sort -u)
  missing_server=$(comm -23 <(printf '%s\n' "$clone_list") <(printf '%s\n' "$server_list"))
  if [ -n "$missing_server" ]; then
    echo "== repos present locally but MISSING on the server (recreate from the local clone!):"
    printf '%s\n' "$missing_server"
  else
    echo "== local clones: all present on the server"
  fi
fi
