#!/bin/bash
# edge-guard: watches the estate's edge invariants every 10 minutes.
# Alerts Telegram on STATE CHANGE only.
#  1. exactly ONE cloudflared per host (a duplicate with the same tunnel
#     credentials caused days of 200/404 flapping - 2026-12-21)
#  2. key docker publishes still bound (daemon churn silently drops them)
# Runs on services01. Installed 2026-12-22.
source /root/.telegram-alert.env 2>/dev/null
STATE=/run/edge-guard.state
alert() {
  curl -sS -m 10 "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
    -d chat_id="${TELEGRAM_CHAT_ID}" -d text="$1" > /dev/null 2>&1
}
fails=""

# 1. duplicate tunnel processes on this host
n=$(pgrep -xc cloudflared 2>/dev/null || echo 0)
[ "$n" -gt 1 ] && fails="$fails services01-cloudflared-x$n"

# 2. critical publishes
check_port() { # name container port
  docker port "$2" "$3" 2>/dev/null | grep -q . || fails="$fails publish-$1"
}
check_port forgejo   operations-forgejo   3000
check_port traefik   proxy-traefik        443
check_port ferro     ferro-server         8080
check_port vm        monitoring-victoriametrics 8428
docker port operations-postgres-forgejo 5432 2>/dev/null | grep -q . || fails="$fails publish-forgejo-db"

prev=$(cat "$STATE" 2>/dev/null)
if [ -n "$fails" ]; then
  [ "$prev" != "$fails" ] && alert "EDGE ALERT:$fails" && echo "$fails" > "$STATE"
else
  [ -n "$prev" ] && alert "EDGE OK: recovered" && rm -f "$STATE"
fi
exit 0
