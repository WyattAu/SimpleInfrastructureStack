# cloudflared metrics scrape fix (2026-12-30)

The monitoring VM's `cloudflared` scrape job pointed at
`host.docker.internal:4788` which resolved to `172.17.0.1` (docker0). Two
problems made every scrape fail (`up{job="cloudflared"} = 0` since the
services01 migration):

1. `docker0` is DOWN/NO-CARRIER on hosting01 (nothing uses the default
   bridge); traffic to `172.17.0.1` from a container on a custom bridge
   (172.21.0.0/16) is hairpinning into the host and gets UFW-blocked.
2. UFW on hosting01 is default-DROP for INPUT; only 22/tcp from the LAN was
   allowed, so port 4788 (cloudflared metrics, bound on `*:4788`) was
   unreachable from the docker subnets.

Fix applied on hosting01 (verified: `hostgw-OK`, `vmip-OK`,
`up{job="cloudflared"} = 1`):

```bash
sudo ufw allow from 172.21.0.0/16 to any port 4788 proto tcp comment "VM monitoring scrape of cloudflared (backend_net)"
sudo ufw allow from 172.20.0.0/16 to any port 4788 proto tcp comment "VM monitoring scrape of cloudflared (data_net)"
```

Ops note: these are infrastructure-port allows for the monitoring plane.
If the cloudflared metrics port changes, update both the scrape target
(SIS stacks/monitoring/victoriametrics/scrape.yml) and these rules.


## Follow-up: cf-workers-bouncer progress (2026-12-31)

The CrowdSec Cloudflare Workers bouncer was separately broken (1545+ restart
loop). Two real bugs fixed this round, one remaining operator task:

1. FIXED - wrong mount: the docker.io image entrypoint reads
   `/etc/crowdsec/bouncers/crowdsec-cloudflare-worker-bouncer.yaml`, but the
   compose only mounted `./config/workers-bouncer:/config`. Added a second
   mount putting config.yaml at the entrypoint path. Compose patched live.
2. FIXED - wrong YAML schema: the `token:` was nested under
   `zones[].actions[]`; upstream requires it at the account level (sibling
   of `id`). Moved and re-indented (verified parse via the standalone binary
   locally: "Using API key auth").
3. FIXED (2026-12-31) - after the mount+schema fixes the bouncer reached
   CrowdSec but still crashed twice more:
   a. `stream decision is nil`: the crowdsec volume rebuild lost the
      bouncer registration. `cscli bouncers add cf-workers-bouncer` and
      pasted the fresh key into `lapi_key:` in config.yaml.
   b. `the account "" is missing token`: the docker.io image entrypoint
      reads `/etc/crowdsec/bouncers/crowdsec-cloudflare-worker-bouncer.yaml`
      (not /config), AND the token must sit at the ACCOUNT level (sibling of
      `id`, 10-space indent inside `accounts:`), not nested under zones.
   Final state: `cscli bouncers list` shows cf-workers-bouncer v0.0.18
   pulling via api-key; container Up, 0 fatals. KV write worked with the
   existing CF token (the 10013 error in round 1 was from the empty
   account'' the parser saw before the token fix).
