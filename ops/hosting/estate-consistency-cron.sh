#!/usr/bin/env bash
# Runs the hostname consistency checks and alerts Telegram on failure.
# Installed as a systemd user timer (estate-consistency.timer, every 6h).
set -uo pipefail
REPO=$HOME/dev/src/github.com/WyattAu/SimpleInfrastructureStack
LOG=/tmp/opencode/estate-consistency.log
mkdir -p /tmp/opencode
{
  echo "== $(date -u +%FT%TZ)"
  timeout 240 python3 "$REPO/ops/hosting/gen-tunnel-config.py" --check
  TUNNEL_RC=$?
  timeout 240 "$REPO/ops/hosting/hostname-consistency.sh"
  echo "tunnel-check rc=$TUNNEL_RC"

  echo "== compose YAML validation"
  COMPOSE_BAD=0
  for f in "$REPO"/stacks/*/docker-compose.yml; do
    python3 -c "import yaml,sys; yaml.safe_load(open(sys.argv[1]))" "$f" 2>/dev/null || { echo "INVALID $f"; COMPOSE_BAD=$((COMPOSE_BAD+1)); }
  done
  echo "invalid composes: $COMPOSE_BAD"

  echo "== retired fact scan (docs)"
  # addresses/names retired by migrations; they must not reappear as current facts
  RETIRED='192\.168\.1\.3([^0-9]|$)|com\.example\.fresco'
  grep -rnE "$RETIRED" "$REPO"/docs "$REPO"/AGENTS.md 2>/dev/null | grep -avE 'RETIRED|historical|was |retired|plan/' | head -5
} > "$LOG" 2>&1

if ! grep -q '^OK: all' "$LOG" || grep -q 'unbound variable\|DRIFT' "$LOG"; then
  TOKEN=$(cat "$HOME/.config/opencode/keys/telegram-clawdius-bot" 2>/dev/null)
  CHAT=$(cat "$HOME/.config/opencode/keys/telegram-chat" 2>/dev/null)
  if [ -n "$TOKEN" ] && [ -n "$CHAT" ]; then
    curl -sS -m 10 "https://api.telegram.org/bot$TOKEN/sendMessage" \
      -d chat_id="$CHAT" \
      -d text="ESTATE CONSISTENCY FAILED on $(hostname) - see $LOG" > /dev/null 2>&1
  fi
fi
