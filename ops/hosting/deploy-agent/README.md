# deploy-agent + CF Worker - webhook-triggered deploys

Replaces the NAS-hosted `infra-webhook` container. GitHub pushes to
`WyattAu/SimpleInfrastructureStack` (branch `main`) that touch
`stacks/<name>/**` are applied on services01 with
`docker compose up -d` in `/opt/stacks/<name>`.

```text
GitHub push
  -> deploy.wyattau.com        CF Worker (optional): HMAC check at the edge
  -> deploy-signal.wyattau.com tunnel -> services01:9443 deploy-agent
      HMAC check -> flock -> refresh /opt/infra-src (pull-only reference)
      -> docker compose up -d per changed stack (detached, logged)
```

## Deploy agent (required)

```bash
# on services01
sudo install -d -m 700 /opt/stacks/deploy-agent
sudo scp ops/hosting/deploy-agent/deploy-agent.py root@services01:/opt/stacks/deploy-agent/
# secret = the same GitHub webhook HMAC secret the old NAS webhook used
sudo scp <secret-file> root@services01:/opt/stacks/deploy-agent/.secret  # 0600
sudo cp ops/hosting/deploy-agent/deploy-agent.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now deploy-agent
```

Test without GitHub:

```bash
BODY='{"ref":"refs/heads/main","repository":{"full_name":"WyattAu/SimpleInfrastructureStack"},"commits":[{"modified":["stacks/ferro/docker-compose.yml"]}]}'
SIG="sha256=$(printf '%s' "$BODY" | openssl dgst -sha256 -hmac "$(cat .secret)" -hex | awk '{print $2}')"
curl -sS -X POST <https://deploy-signal.wyattau.com/deploy> \
  -H "Content-Type: application/json" -H "X-GitHub-Event: push" \
  -H "X-Hub-Signature-256: $SIG" -d "$BODY"
```

## CF Worker (optional edge filter)

Same HMAC secret; adds edge rejection before traffic reaches the LAN.
The agent re-validates, so the Worker holds no deploy authority.

```bash
cd ops/hosting/cf-worker
npx wrangler secret put WEBHOOK_SECRET
npx wrangler secret put DEPLOY_ENDPOINT   # <https://deploy-signal.wyattau.com/deploy>
npx wrangler deploy
```

`deploy.wyattau.com` becomes a Worker custom domain (wrangler.toml
`routes`), overriding the old tunnel CNAME for that hostname.

## Tunnel

`deploy-signal.wyattau.com` -> `<http://192.168.0.136:9443>` on tunnel
4efe9873 (services01). DNS: CNAME `<record>` ->
`4efe9873-....cfargotunnel.com`.

## Rotation note

The old webhook secret was committed in cleartext in
`stacks/webhook/hooks.yaml` (historical). Rotate: new secret in
`/opt/stacks/deploy-agent/.secret` + update the GitHub webhook secret

+ `wrangler secret put WEBHOOK_SECRET`.
