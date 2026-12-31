# ferro rclone sync — the working sync story

ferro's WebDAV is a full rclone backend (verified: listing, copy,
round-trip sha1-identical). This is the sync story today — no
polished desktop client needed for file sync.

## Setup (once per machine)

1. Mint a token (password grant, ferro client):

```bash
TOKEN=$(curl -s -X POST https://auth.wyattau.com/realms/company-realm/protocol/openid-connect/token \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  -H 'User-Agent: Mozilla/5.0' \
  --data-urlencode 'grant_type=password' \
  --data-urlencode 'client_id=ferro' \
  --data-urlencode "client_secret=$FERRO_OIDC_CLIENT_SECRET" \
  --data-urlencode 'username=<your user>' \
  --data-urlencode "password=$FERRO_PASSWORD" \
  --data-urlencode 'scope=openid profile email' | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
```

2. Write the rclone config (`~/.config/rclone/rclone.conf`):

```ini
[ferro]
type = webdav
url = https://ferro.wyattau.com/dav
vendor = other
headers = Authorization,Bearer <TOKEN>
```

3. Verify: `rclone lsd ferro:` — lists your ferro tree.

## Sync

```bash
rclone sync ~/Documents ferro:Documents --progress   # push
rclone sync ferro:Documents ~/Documents --progress   # pull
rclone bisync ~/Documents ferro:Documents            # bidirectional
rclone mount ferro: /mnt/ferro --daemon              # full mount
```

The token expires (900 s for the password grant) — re-mint per session,
or use a long-lived token from the keycloak admin once the client-level
lifespan override is configured. For unattended machines: a systemd timer
that re-mints + rewrites the config header before each sync run.

## Known limits

- rclone cannot refresh OIDC tokens itself — the token re-mint per
  session is the current pattern (the ferro OIDC-mode API keys build
  removes this: api-keys handler + OIDC UserInfo wiring is DONE in
  ferro commit 19bfdbe7 — the API keys authenticate with
  `Authorization: Bearer <api-key>` and do not expire per-session).
- Bisync needs `--resync` on the first run.
