# Security audit - server fleet - 2026-12-03

**Scope**: TrueNAS (192.168.0.110), hosting01/PVE (192.168.0.120),
docker01 tenant (192.168.0.127), docker02 staging (192.168.0.129),
runner01 (192.168.0.135), plus the exposure surface (Cloudflare
tunnels, no inbound ports by design). Method: live sshd effective-state
dumps, listening-surface sweeps, secret-file permission checks, auth
failure review, Docker socket/TCP exposure checks. Evidence inline.

---

## Findings - fixed during this audit

| # | Finding | Severity | Fix |
|---|---|---|---|
| 1 | **runner01**: ssh password auth enabled + wyatt's password set to a value that appears in session logs (`build9004`) | **medium** (LAN-only box, but a logged credential) | password locked (`passwd -l wyatt`), `PasswordAuthentication no` enforced, key-only verified twice |
| 2 | **hosting01**: root SSH permitted **password authentication** (`sshd -T`: `passwordauthentication yes`) | medium (LAN-only, but the hypervisor root) | `PasswordAuthentication no` enforced; `PermitRootLogin` is key-only (`without-password`); key auth re-verified post-reload |
| 3 | **monitoring/.env** world-readable (644) - carries the monitoring stack's credentials | low | chmod 600 (compose reads it as root at up-time) |
| 4 | **The alerting pipeline was silently broken** - vmalert/grafana resolved victoriametrics to an unroutable data_net IP (docker embedded DNS multi-network trap); ALL rule evaluations failed | medium (monitoring blind = incidents unalerted) | vmalert, alertmanager, grafana attached to data_net; rules execute with 0 errors; `host_stability` alerts added (see STABILITY-AUDIT.md) |

## Findings - verified clean

| Area | Evidence |
|---|---|
| TrueNAS SSH | `PermitRootLogin without-password` (key-only), `PasswordAuthentication no`, `/root/.ssh` 700, no fail2ban needed (LAN + keys); the 24h auth failures = the audit's own BatchMode probes |
| TrueNAS secrets | b2.env 600, forgejo .env 600, monitoring .env → 600 (fixed); no world-writable files in /mnt/pool_HDD_x2/infra or /srv |
| hosting01 SSH | now key-only (finding 2); SPICE proxy :3128 = the legit PVE console service (not squid); PVE UI :8006 LAN-only by design; rpcbind :111 unused (0 NFS mounts) - LAN-only, low |
| docker02 | key-only ssh, docker TCP not exposed, publishes staging-LAN only |
| docker01 (tenant) | wyatt password **locked**, tenant .env 600, publishes per design (8081 LAN, 22, node-exporter) |
| runner01 (after fix 1) | key-only, docker TCP not exposed, publishes none |
| Perimeter | **No inbound WAN ports anywhere** - the entire public surface is Cloudflare-managed tunnels + the CF-proxied Render origin; the router forwards nothing auditable from here (verify on the router UI once) |
| Updates | TrueNAS 25.04.2.6 (current point release, applied 2026-12-02); the EIR images carry vuln-sla-monitor + daily CVE scans (GitHub Actions, green) |

## Findings - accepted / documented

| Item | Rationale |
|---|---|
| `tunnel/credentials.json` 644 | cloudflared runs non-root and must read it at start; the only local users are root + truenas_admin (both admins). Tightening requires a GID dance for zero real risk reduction on a single-admin box |
| Docker socket mounts in CI runners | docker02-runner01 and runner01 mount the host socket - runner containers are root-equivalent on their hosts. Accepted: dedicated staging/CI VMs, no tenant co-location, the images are estate-built |
| TrueNAS root login `without-password` | the TrueNAS default; key-only in practice (password auth off) |
| `ipa-epn.timer` failed at boot | TrueNAS packaging noise (FreeIPA timer on a non-IPA box), harmless |

## Residual recommendations

1. **Buy the UPS** (Appendix A has the runbook) - power is the one

   unprotected failure class.

2. **Replace the WD1001FALS** (Appendix B) - age, not SMART failure.
3. **Router UI check** (one-time): confirm no legacy port-forwards exist

   on the .0.x router - this audit covers the hosts, not the consumer
   router's NAT table.

4. **peptide-web CI** (joshkad's repo): the `peptide-web` label now

   exists on docker02-runner01; the repo's next push runs CI for the
   first time in months - expect code-level findings that predate the
   fix.

5. **The forgejo v17 line**: after v15.0.12 soaks, bump the EIR

   Dockerfile to v17.x in a MAJOR-steps pass (15 → 17 skips 16 -
   acceptable for forgejo but test the DB migrations on a clone of the
   data volume first).
