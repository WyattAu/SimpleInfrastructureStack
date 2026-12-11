#!/bin/bash
# r730-config-capture.sh - capture the R730's golden configuration state.
# Dumps BIOS boot mode/order, NVRAM boot entries, PERC storage layout and
# iDRAC firmware info via Redfish so post-change diffs are instant.
# Credentials: ~/.config/opencode/keys/idrac-hosting01.env (0600).
# Usage: r730-config-capture.sh [output-dir]
set -euo pipefail
ENV_FILE="${IDRAC_ENV_FILE:-$HOME/.config/opencode/keys/idrac-hosting01.env}"
OUT="${1:-$(dirname "$0")/state/r730/$(date +%Y-%m-%d_%H%M)}"
[ -r "$ENV_FILE" ] || { echo "missing $ENV_FILE" >&2; exit 1; }
[ "$(stat -c '%a' "$ENV_FILE")" = "600" ] || { echo "refusing: $ENV_FILE must be 0600" >&2; exit 1; }
# shellcheck disable=SC1090
set -a; source "$ENV_FILE"; set +a
mkdir -p "$OUT"
get() { # $1 = redfish path, $2 = out file, $3 = follow members (optional)
    curl -sk -u "$IDRAC_USER:$IDRAC_PASSWORD" --max-time 60 "https://$IDRAC_HOST$1" -o "$OUT/$2" -w "%{http_code}" || echo "000"
}
echo "capturing from $IDRAC_HOST into $OUT"
S=$(get /redfish/v1/Systems/System.Embedded.1 system.json)
B=$(get /redfish/v1/Systems/System.Embedded.1/BootOptions bootoptions.json)
M=$(get /redfish/v1/Managers/iDRAC.Embedded.1 manager.json)
T=$(get /redfish/v1/Systems/System.Embedded.1/Storage storage.json)
echo " system=$S bootoptions=$B manager=$M storage=$T"
# per-boot-option detail (device paths)
if [ "$B" = "200" ]; then
    for id in $(python3 -c "
import json
d=json.load(open('$OUT/bootoptions.json'))
print(' '.join(m['@odata.id'].split('/')[-1] for m in d.get('Members',[])))" 2>/dev/null); do
        get "/redfish/v1/Systems/System.Embedded.1/BootOptions/$id" "bootopt-$id.json" > /dev/null
    done
fi
# per-storage-controller detail
if [ "$T" = "200" ]; then
    for id in $(python3 -c "
import json
d=json.load(open('$OUT/storage.json'))
print(' '.join(m['@odata.id'].split('/')[-1] for m in d.get('Members',[])))" 2>/dev/null); do
        get "/redfish/v1/Systems/System.Embedded.1/Storage/$id" "storage-$id.json" > /dev/null
    done
fi
# summary
python3 - "$OUT" <<'PYEOF'
import json, sys, glob, os
out = sys.argv[1]
lines = ["# R730 configuration snapshot", ""]
def load(name):
    try: return json.load(open(os.path.join(out, name)))
    except Exception: return {}
s = load("system.json"); m = load("manager.json")
lines.append(f"- Host power: {s.get('PowerState')} | health: {s.get('Status',{}).get('HealthRollup')} | BIOS: {s.get('BiosVersion')}")
lines.append(f"- iDRAC firmware: {m.get('FirmwareVersion')}")
boot = s.get("Boot", {})
lines.append(f"- Boot override: {boot.get('BootSourceOverrideEnabled')} / {boot.get('BootSourceOverrideTarget')}")
lines.append(f"- Boot order: {boot.get('BootOrder')}")
lines.append("- NVRAM boot entries:")
for f in sorted(glob.glob(os.path.join(out, "bootopt-*.json"))):
    d = json.load(open(f))
    lines.append(f"  - {d.get('BootOptionReference')}: {str(d.get('DisplayName',''))[:44]} | {str(d.get('UefiDevicePath',''))[:70]}")
lines.append("- Storage controllers:")
for f in sorted(glob.glob(os.path.join(out, "storage-*.json"))):
    d = json.load(open(f))
    for c in d.get("StorageControllers", []) or []:
        lines.append(f"  - {c.get('Model')} fw {c.get('FirmwareVersion')} health {c.get('Status',{}).get('HealthRollup')} drives {d.get('Drives@odata.count')}")
open(os.path.join(out, "SUMMARY.md"), "w").write("\n".join(lines) + "\n")
print("\n".join(lines))
PYEOF
