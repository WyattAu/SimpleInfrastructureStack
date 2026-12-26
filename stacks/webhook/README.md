# RETIRED 2026-12-26 — replaced by ops/hosting/deploy-agent/ + ops/hosting/cf-worker/

The NAS-hosted `infra-webhook` container (this stack) is stopped and will
not return: it required docker.sock, SSH keys and SOPS age keys on the
deploy host. The replacement validates GitHub HMAC-SHA256 and runs
`docker compose up -d` per changed stack on services01 — see
`ops/hosting/deploy-agent/README.md` for the live architecture.

These files are kept as historical reference only. Note `hooks.yaml`
historically contained the webhook secret in cleartext — rotation is
tracked in deploy-agent/README.md.
