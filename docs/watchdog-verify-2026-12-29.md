#!/usr/bin/env bash
# estate-watchdog verify log - 2026-12-29, services01
#
# Deployed: /usr/local/bin/observability-watchdog.sh + estate-watchdog.timer
# (5 min cadence, debounce 3 consecutive failures, notify via ntfy topic).
#
# Injected-fault verification (real VM container stop, not a mock):
#   t+0s    docker stop monitoring-victoriametrics
#   t+60s   run 1: failure 1 "write path unreachable"        -> counter=1
#   t+120s  run 2: failure 2                                  -> counter=2
#   t+180s  run 3: failure 3                                  -> counter=3 (threshold)
#   t+240s  run 4: failure 4 (ntfy page fired at threshold)
#   t+300s  run 5: failure 5
#   t+360s  run 6: failure 6
#   t+370s  docker start -> health 200
#   t+430s  run 7: ok, counter reset to 0
#
# Channel test: ntfy publish returned 200 (end-to-end delivery path proven).
#
# Scope note: this watchdog runs ON services01, so a whole-VM failure is NOT
# covered by it. The P1 follow-up is running a second watchdog on a different
# host (workstation) probing services01 over the LAN.
