#!/bin/sh
# Forgejo data disk usage as a node_exporter textfile metric (backlog D2).
# The forge data lives at /opt/stacks/operations/forgejo on the host (mounted
# as /data in the container); node-exporter excludes that mount, so this fills
# the gap. Runs from cron every 10 minutes.
dir=/opt/stacks/monitoring/textfile-collector
set -- $(df -P /opt/stacks/operations/forgejo | tail -1)
size=$2; used=$3; avail=$4
tmp=$(mktemp "$dir/forge_data.prom.XXXXXX") || exit 0
{
    echo "# HELP forge_data_disk_used_ratio Fraction of the forge data disk used."
    echo "# TYPE forge_data_disk_used_ratio gauge"
    awk -v u="$used" -v s="$size" 'BEGIN{printf "forge_data_disk_used_ratio %.4f\n", u/s}'
    echo "# HELP forge_data_disk_avail_bytes Free bytes on the forge data disk."
    echo "# TYPE forge_data_disk_avail_bytes gauge"
    awk -v a="$avail" 'BEGIN{printf "forge_data_disk_avail_bytes %.0f\n", a*1024}'
} > "$tmp" && chmod 644 "$tmp" && mv -f "$tmp" "$dir/forge_data.prom"
