#!/usr/bin/env bash
# estate-repin-check.sh - verify extra_hosts pins match live container IPs.
# Fails (exit 1) when a pin is stale, so the watchdog stack can page.
#
# Deployed on services01 at /usr/local/bin/estate-repin-check.sh with
# estate-repin-check.timer (5 min). KEEP IN SYNC with the deployed copy.
set -u
fail=0
for pair in monitoring-victoriametrics monitoring-alertmanager; do
  export PAIR="$pair"
  pinned=$(docker inspect monitoring-vmalert --format '{{json .HostConfig.ExtraHosts}}' 2>/dev/null \
    | python3 -c '
import json, sys, os
name = os.environ["PAIR"]
try:
    for h in json.load(sys.stdin):
        if h.startswith(name + ":"):
            print(h.split(":")[1])
except Exception:
    pass
')
  live=$(docker inspect "$pair" --format '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' 2>/dev/null)
  if [ -z "$pinned" ]; then
    echo "REPIN-MISSING: no pin for $pair"
    fail=1
    continue
  fi
  if echo " $live " | grep -q " $pinned "; then
    echo "OK: $pair pin $pinned is live"
  else
    echo "REPIN-STALE: $pair pinned to $pinned but live IPs are: $live"
    fail=1
  fi
done
exit $fail
