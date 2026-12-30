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
