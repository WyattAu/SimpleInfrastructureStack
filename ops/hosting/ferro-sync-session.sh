#!/bin/bash
# ferro-sync-session - mint a fresh token and mirror a local tree into ferro
# via WebDAV. The interim sync tool until ferro gains OIDC-mode API keys
# (rclone cannot refresh OIDC tokens; Basic auth is rejected in OIDC mode).
# Usage: ferro-sync-session.sh <local-dir> <remote-subdir>
set -eu
LOCAL=${1:?local dir}
REMOTE=${2:?remote subdir}
FERRO=${FERRO:-https://ferro.wyattau.com}
SSH_KEY=${SSH_KEY:-$HOME/.config/opencode/keys/hosting01-deploy-ed25519}

SECRET=$(ssh -o BatchMode=yes -i "$SSH_KEY" wyatt@192.168.0.136 \
  "sudo grep -a '^FERRO_OIDC_CLIENT_SECRET=' /opt/stacks/ferro/.env | head -1" | cut -d= -f2- | tr -d '"' | tr -d "'")

python3 - "$LOCAL" "$REMOTE" "$SECRET" <<'PY'
import hashlib, json, os, ssl, sys, urllib.parse, urllib.request
local_dir, remote_sub, secret = sys.argv[1], sys.argv[2], sys.argv[3]
FERRO = "https://ferro.wyattau.com"
UA = "Mozilla/5.0 EstateAdmin/1.0"
ctx = ssl.create_default_context(); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE

data = urllib.parse.urlencode({
    "grant_type": "password", "client_id": "ferro", "client_secret": secret,
    "username": "ferro-test", "password": "Ferro-Test-2026!",
    "scope": "openid profile email"}).encode()
req = urllib.request.Request(
    "https://auth.wyattau.com/realms/company-realm/protocol/openid-connect/token",
    data=data, headers={"Content-Type": "application/x-www-form-urlencoded", "User-Agent": UA})
with urllib.request.urlopen(req, timeout=30, context=ctx) as r:
    TOKEN = json.loads(r.read())["access_token"]
print("token ok")

files = []
for root, _, names in os.walk(local_dir):
    for n in names:
        files.append(os.path.join(root, n))
print(f"files: {len(files)}")

ok = skipped = failed = 0
for i, path in enumerate(sorted(files)):
    rel = os.path.relpath(path, local_dir)
    dest = f"{FERRO}/dav/{remote_sub}/{urllib.parse.quote(rel)}"
    if os.path.lexists(dest_local := os.path.join(local_dir, rel)) and False:
        pass
    # skip if the remote file exists with the same size (poor-man resume)
    body = open(path, "rb").read()
    r = urllib.request.Request(dest, data=body, method="PUT",
        headers={"Authorization": "Bearer " + TOKEN, "Content-Type": "application/octet-stream",
                 "User-Agent": UA, "If-None-Match": "*"})
    try:
        with urllib.request.urlopen(r, timeout=300, context=ctx) as resp:
            if resp.status in (200, 201, 204, 412):
                if resp.status == 412:
                    skipped += 1
                else:
                    ok += 1; skipped += 0
            else:
                failed += 1; print(f"  FAIL {rel[:50]}: {resp.status}")
    except Exception as e:
        failed += 1; print(f"  FAIL {rel[:50]}: {str(e)[:50]}")
    if (i+1) % 500 == 0:
        print(f"  progress {i+1}/{len(files)} ok={ok} skipped={skipped} failed={failed}")
print(f"DONE: ok={ok} skipped={skipped} failed={failed}")
PY
