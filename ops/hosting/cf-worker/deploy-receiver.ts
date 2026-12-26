// deploy.wyattau.com — Cloudflare Worker: GitHub webhook edge filter.
//
// Validates the GitHub HMAC-SHA256 signature at the edge and forwards the
// RAW body plus the original signature headers to the services01 deploy
// agent. The agent independently re-validates the same signature, so the
// Worker holds no authority of its own: it cannot forge a deploy, only
// relay (or drop) one.
//
// The deploy agent works with or without this Worker — pointing the GitHub
// webhook straight at the agent's tunnel hostname gives the same security
// (HMAC is the only credential either side accepts).
//
// Secrets (set via `wrangler secret put`):
//   WEBHOOK_SECRET   — GitHub webhook HMAC secret (same one the agent holds)
//   DEPLOY_ENDPOINT  — agent URL, e.g. https://deploy-signal.wyattau.com/deploy

export interface Env {
  WEBHOOK_SECRET: string;
  DEPLOY_ENDPOINT: string;
}

const MAX_BODY = 25 * 1024 * 1024; // GitHub webhook payload cap

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    if (request.method !== "POST") {
      return json({ error: "method not allowed" }, 405);
    }

    const sig = request.headers.get("X-Hub-Signature-256");
    if (!sig) {
      return json({ error: "missing signature" }, 403);
    }

    const body = await request.arrayBuffer();
    if (body.byteLength > MAX_BODY) {
      return json({ error: "payload too large" }, 413);
    }

    const valid = await crypto.subtle.verify(
      "HMAC",
      await crypto.subtle.importKey(
        "raw",
        new TextEncoder().encode(env.WEBHOOK_SECRET),
        { name: "HMAC", hash: "SHA-256" },
        false,
        ["sign"],
      ),
      hexToBuf(sig.replace(/^sha256=/, "")),
      body,
    );
    if (!valid) {
      return json({ error: "invalid signature" }, 403);
    }

    // Ping (webhook creation handshake): acknowledge without forwarding.
    const event = request.headers.get("X-GitHub-Event") ?? "push";
    if (event === "ping") {
      return json({ message: "pong" }, 200);
    }
    if (event !== "push") {
      return json({ message: `ignored event: ${event}` }, 200);
    }

    let payload: { ref?: string; repository?: { full_name?: string } };
    try {
      payload = JSON.parse(new TextDecoder().decode(body));
    } catch {
      return json({ error: "invalid JSON" }, 400);
    }

    if (payload.ref !== "refs/heads/main") {
      return json({ message: `ignored ref: ${payload.ref}` }, 200);
    }

    // Forward the RAW body + original signature headers. The agent
    // re-validates the signature, so these bytes must not be altered.
    const fwd = await fetch(env.DEPLOY_ENDPOINT, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-GitHub-Event": event,
        "X-Hub-Signature-256": sig,
        "X-GitHub-Delivery": request.headers.get("X-GitHub-Delivery") ?? "",
      },
      body: body,
    });
    return new Response(await fwd.text(), {
      status: fwd.status,
      headers: { "Content-Type": "application/json" },
    });
  },
};

function json(obj: unknown, status: number): Response {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function hexToBuf(hex: string): ArrayBuffer {
  const clean = hex.trim();
  const buf = new Uint8Array(clean.length / 2);
  for (let i = 0; i < buf.length; i++) {
    buf[i] = parseInt(clean.substr(i * 2, 2), 16);
  }
  return buf.buffer;
}
