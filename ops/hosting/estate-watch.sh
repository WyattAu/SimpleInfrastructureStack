#!/bin/bash
# Off-host estate watchdog (runs on the NAS - the witness that survives
# services01). Alerts Telegram on state CHANGE only.
# Installed 2026-12-21; extended 2026-12-22 with pool capacity and
# snapshot-pin detection (the 68G/28.7G pinned-archive incidents).
source /root/.telegram-alert.env 2>/dev/null
STATE=/tmp/estate-watch.state
alert() {
  curl -sS -m 10 "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
    -d chat_id="${TELEGRAM_CHAT_ID}" -d text="$1" > /dev/null 2>&1
}
fails=""
ping -c 2 -W 2 192.168.0.136 > /dev/null 2>&1 || fails="$fails services01-ping"
curl -sk -m 12 -o /dev/null https://forgejo.wyattau.com/user/login || fails="$fails forgejo-public"
timeout 5 bash -c 'cat < /dev/null > /dev/tcp/192.168.0.120/8006' 2>/dev/null || fails="$fails hosting01-pve"

# pool capacity: warn >= 90%
cap=$(zpool list -H -o capacity pool_HDD_x2 2>/dev/null | tr -d '%')
[ -n "$cap" ] && [ "$cap" -ge 90 ] && fails="$fails pool-${cap}pct"

# snapshot pins: any snapshot holding > 5G (pinned pruned archives)
pins=$(zfs list -t snapshot -Hp -o name,used -r pool_HDD_x2 2>/dev/null | awk '$2 > 5368709120 {print $1}' | head -3)
[ -n "$pins" ] && fails="$fails snapshot-pin($(echo $pins | wc -w))"

# backup freshness: newest vzdump archive and newest restic log < 48h
newest_arch=$(find /mnt/pool_HDD_x2/vzdump/dump -name 'vzdump-qemu-*.vma.zst' -mmin -2880 2>/dev/null | head -1)
[ -z "$newest_arch" ] && fails="$fails vzdump-stale-48h"
newest_restic=$(find /mnt/pool_HDD_x2/tank/datasources/sis/backups -maxdepth 1 -name 'backup-*.log' -mmin -2880 2>/dev/null | head -1)
[ -z "$newest_restic" ] && fails="$fails restic-stale-48h"

prev=$(cat "$STATE" 2>/dev/null)
if [ -n "$fails" ]; then
  [ "$prev" != "$fails" ] && alert "ESTATE ALERT:$fails" && echo "$fails" > "$STATE"
else
  [ -n "$prev" ] && alert "ESTATE OK: recovered" && rm -f "$STATE"
fi
exit 0
