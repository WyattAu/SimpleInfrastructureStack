#!/bin/bash
# r730-drift-check.sh - the daily drift alarm (the prevention plan's gap).
#
# Captures the R730's live configuration and diffs it against the newest
# prior snapshot. Any drift (BIOS boot mode/order, PERC layout, iDRAC fw)
# = exit 1 + an alert line. This is the control that would have caught the
# Dec 10/11 incident the morning it happened.
#
# Usage: r730-drift-check.sh [--alert-log <path>]
# Exit: 0 = no drift, 1 = drift (or capture failure), the diff printed.
set -uo pipefail
HERE="$(dirname "$(readlink -f "$0")")"
STATE_DIR="$HERE/state/r730"
ALERT_LOG="${ALERT_LOG:-/tmp/opencode/ops-alerts.log}"
[ "${1:-}" = "--alert-log" ] && ALERT_LOG="$2"
mkdir -p "$ALERT_LOG" 2>/dev/null; ALERT_LOG="${ALERT_LOG%/*}/$(basename "$ALERT_LOG")"
mkdir -p "${ALERT_LOG%/*}" 2>/dev/null || true

# the reference: the newest snapshot BEFORE this run
REF="$(ls -d "$STATE_DIR"/[0-9]* 2>/dev/null | sort | tail -1 || true)"
if [ -z "$REF" ]; then
  echo "no reference snapshot -- this run becomes the reference" >&2
  "$HERE/r730-config-capture.sh" >/dev/null
  exit 0
fi

OUT="$STATE_DIR/$(date +%Y-%m-%d_%H%M)"
if ! "$HERE/r730-config-capture.sh" "$OUT" >/dev/null 2>&1; then
  msg="$(date -u +%FT%TZ) ALERT r730-drift: capture FAILED (iDRAC unreachable?)"
  echo "$msg" | tee -a "$ALERT_LOG"
  exit 1
fi

DIFF="$(diff -u "$REF/SUMMARY.md" "$OUT/SUMMARY.md" 2>/dev/null || true)"
if [ -n "$DIFF" ]; then
  echo "DRIFT vs $REF:"
  echo "$DIFF"
  echo "$(date -u +%FT%TZ) ALERT r730-drift: configuration changed vs $(basename "$REF")" >> "$ALERT_LOG"
  exit 1
fi
echo "no drift vs $(basename "$REF")"
# keep the newest snapshot as the rolling reference; prune old ones
ls -d "$STATE_DIR"/[0-9]* 2>/dev/null | sort | head -n -5 | xargs -r rm -rf
exit 0
