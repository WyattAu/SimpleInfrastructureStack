#!/usr/bin/env python3
"""deploy-agent — GitHub webhook receiver on services01.

Replaces the NAS-hosted infra-webhook container. Runs as a host-native
systemd service (no container, no docker.sock mount): it receives GitHub
push webhooks via the Cloudflare tunnel, validates the HMAC-SHA256
signature, extracts which stacks/ changed, and applies them with
`docker compose up -d` — one stack per changed directory.

Security model:
  - The ONLY credential is the GitHub webhook HMAC secret (0600 file).
  - The signature is verified before anything else happens.
  - Deploys run detached (GitHub gets a 202 immediately; its 10s webhook
    timeout never truncates a deploy).
  - An flock prevents concurrent deploys; a second signal while one is
    running returns 409 and is dropped (the next push re-deploys).

Works with or without the CF Worker: if the webhook points straight here
through the tunnel, the same HMAC check happens locally.

Files:
  /opt/stacks/deploy-agent/deploy-agent.py   this service
  /opt/stacks/deploy-agent/.secret           GitHub webhook HMAC secret (0600)
  /var/log/deploy-agent.log                  request + deploy log
"""

import fcntl
import hashlib
import hmac
import json
import os
import subprocess
import sys
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SECRET_FILE = "/opt/stacks/deploy-agent/.secret"
LOG_FILE = "/var/log/deploy-agent.log"
LOCK_FILE = "/var/run/deploy-agent.lock"
STACKS_DIR = "/opt/stacks"          # live compose state (deployed here)
REPO_CHECKOUT = "/opt/infra-src"    # pull-only reference copy of the repo
REPO_URL = "https://github.com/WyattAu/SimpleInfrastructureStack.git"
PORT = int(os.environ.get("DEPLOY_AGENT_PORT", "9443"))
MAX_BODY = 25 * 1024 * 1024  # GitHub webhook payload cap
REQUIRED_REPO = "WyattAu/SimpleInfrastructureStack"


def log(msg: str) -> None:
    ts = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    with open(LOG_FILE, "a") as f:
        f.write(f"{ts} {msg}\n")


def read_secret() -> bytes:
    with open(SECRET_FILE, "rb") as f:
        return f.read().strip()


def verify_signature(secret: bytes, body: bytes, header: str | None) -> bool:
    if not header or not header.startswith("sha256="):
        return False
    expected = hmac.new(secret, body, hashlib.sha256).hexdigest()
    return hmac.compare_digest(header[7:].lower(), expected)


def changed_stacks(payload: dict) -> list[str]:
    """Top-level dirs under stacks/ touched by this push."""
    stacks: set[str] = set()
    for commit in payload.get("commits") or []:
        for key in ("modified", "added", "removed"):
            for path in commit.get(key) or []:
                parts = path.split("/")
                if len(parts) >= 2 and parts[0] == "stacks" and parts[1]:
                    stacks.add(parts[1])
    return sorted(stacks)


def deploy_stacks(lock_fd: int, stacks: list[str]) -> None:
    """Run in a detached child. lock_fd is inherited (pass_fds) so the
    flock survives the parent's exit and releases only when we finish."""
    try:
        # Refresh the pull-only reference checkout. NEVER copied over the
        # live stacks (they carry local-only state: .env, mounts, pins) —
        # this is a current reference for humans/agents, not a sync.
        try:
            if not os.path.isdir(os.path.join(REPO_CHECKOUT, ".git")):
                subprocess.run(
                    ["git", "clone", "--depth", "1", "--quiet", REPO_URL, REPO_CHECKOUT],
                    capture_output=True, timeout=300, check=True,
                )
            else:
                subprocess.run(
                    ["git", "-C", REPO_CHECKOUT, "pull", "--ff-only", "--quiet"],
                    capture_output=True, timeout=300, check=True,
                )
            log(f"repo checkout refreshed at {REPO_CHECKOUT}")
        except Exception as e:  # noqa: BLE001 — reference only, never fatal
            log(f"repo checkout refresh failed (non-fatal): {e}")

        for stack in stacks:
            stack_dir = os.path.join(STACKS_DIR, stack)
            compose = os.path.join(stack_dir, "docker-compose.yml")
            if not os.path.isfile(compose):
                log(f"deploy {stack}: no docker-compose.yml, skipping")
                continue
            try:
                r = subprocess.run(
                    ["docker", "compose", "up", "-d", "--remove-orphans"],
                    cwd=stack_dir, capture_output=True, text=True, timeout=1800,
                )
                tail = (r.stdout + r.stderr).strip().splitlines()
                log(f"deploy {stack}: rc={r.returncode} :: {tail[-1] if tail else '(no output)'}")
            except Exception as e:  # noqa: BLE001 — log and continue with other stacks
                log(f"deploy {stack}: ERROR {e}")
        log("deploy run complete")
    finally:
        os.close(lock_fd)  # releases the flock


class Handler(BaseHTTPRequestHandler):
    server_version = "deploy-agent/1.0"

    def log_message(self, fmt, *args):  # route stdlib logging to our file
        log("http: " + (fmt % args))

    def do_POST(self):  # noqa: N802 — stdlib naming
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = 0
        if length > MAX_BODY:
            return self._json(413, {"error": "payload too large"})
        body = self.rfile.read(length) if length else b""

        # 1. HMAC — nothing is trusted before this passes.
        try:
            secret = read_secret()
        except OSError as e:
            log(f"FATAL cannot read secret: {e}")
            return self._json(500, {"error": "agent misconfigured"})
        sig = self.headers.get("X-Hub-Signature-256")
        if not verify_signature(secret, body, sig):
            log(f"reject: bad signature from {self.client_address[0]}")
            return self._json(403, {"error": "invalid signature"})

        event = self.headers.get("X-GitHub-Event") or "push"
        if event == "ping":
            return self._json(200, {"message": "pong"})
        if event != "push":
            return self._json(200, {"message": f"ignored event: {event}"})

        try:
            payload = json.loads(body.decode("utf-8", "replace"))
        except json.JSONDecodeError:
            return self._json(400, {"error": "invalid JSON"})

        repo = (payload.get("repository") or {}).get("full_name", "")
        if repo and repo != REQUIRED_REPO:
            return self._json(200, {"message": f"ignored repo: {repo}"})
        if payload.get("ref") != "refs/heads/main":
            return self._json(200, {"message": f"ignored ref: {payload.get('ref')}"})

        stacks = changed_stacks(payload)
        if not stacks:
            return self._json(200, {"message": "no stacks/ changes; nothing to deploy"})

        # 2. Deploy lock — try non-blocking; drop the signal if busy.
        lock_fd = os.open(LOCK_FILE, os.O_CREAT | os.O_RDWR, 0o600)
        try:
            fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            os.close(lock_fd)
            log(f"drop: deploy already running (push for {','.join(stacks)})")
            return self._json(409, {"error": "deploy already running"})

        # 3. Detach: child keeps the lock fd; parent answers immediately.
        pid = os.fork()
        if pid == 0:
            os.setsid()
            try:
                deploy_stacks(lock_fd, stacks)
            finally:
                os._exit(0)
        os.close(lock_fd)  # parent's copy; child holds the lock
        log(f"accepted: deploy of {','.join(stacks)} (pid {pid})")
        return self._json(202, {"status": "deploying", "stacks": stacks})

    def _json(self, code: int, obj: dict) -> None:
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    log(f"deploy-agent listening on :{PORT}")
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
