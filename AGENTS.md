# SimpleInfrastructureStack — agent instructions

Self-hosted infrastructure stack: TrueNAS SCALE NAS + Proxmox R730
(hosting01) + a workstation that routes between zones. Full audit:
`AUDIT-2026-11-27.md`. DR runbook: `REBUILD.md`. VM provisioning guide:
`ops/hosting/VM-DEPLOYMENT-GUIDE.md`.

## Devices & access

| Device | Address | Access |
|---|---|---|
| TrueNAS SCALE (zone B) | 192.168.1.3 | `ssh -i ~/.ssh/id_ed25519_ferro_test truenas_admin@192.168.1.3` (passwordless sudo) |
| R730 / hosting01 PVE (zone A) | 192.168.0.120 | `ssh -i ~/.config/opencode/keys/hosting01-deploy-ed25519 root@192.168.0.120` |
| docker01 (tenant VM 110) | 192.168.0.127 | same key, `wyatt@` |
| docker02 (staging VM 120) | 192.168.0.129 | same key, `wyatt@` |
| tradebot (VM 130) | 192.168.0.113 | same key, `wyatt@` |
| gpu-lab (VM 150) | 192.168.0.131 | same key, `wyatt@` |
| Workstation (this machine) | 192.168.0.105 / 192.168.1.1 | inter-zone router: enp3s0 = 192.168.1.1/24, wlan0 = 192.168.0.105 |

## Keys & credentials (paths only — never paste contents)

- Estate deploy key (hosting01 root + all guests): `~/.config/opencode/keys/hosting01-deploy-ed25519`
- NAS SSH key: `~/.ssh/id_ed25519_ferro_test`
- PVE API token (terraform): `~/.config/opencode/keys/pve-hosting01-terraform`
- Forgejo API token: `~/.config/opencode/keys/forgejo-api`
- Cloudflare API token: `~/.config/opencode/keys/cloudflare-api-token`
- B2 offsite creds: `/mnt/pool_HDD_x2/infra/secrets/b2.env` on the NAS (0600)

## Services

| Service | URL |
|---|---|
| Forgejo (git + CI) | forgejo.wyattau.com / 192.168.1.3:3000, SSH :2222 |
| authbox (OIDC issuer) | 192.168.1.3:9005 |
| headscale (tailnet coord) | 192.168.1.3:8080 |
| VictoriaMetrics | 192.168.1.3:8428 |
| ferro (NAS dogfood) | 192.168.1.3:8081 |
| Tenant canary | docker02: smoke-files-ferro (prod-20261105) |

## CI runners

Forgejo runners ×2 on the NAS (`sis-rust`, `ubuntu-latest` →
`catthehacker/ubuntu:act-latest`, `docker-host` labels). One runner on
this workstation. The act_runner's actions layer fails jobs at container
setup — workflows here use plain git, not actions/checkout (see
KP/kp_ecom ci-v2 and janus/janus_docs for the pattern).

## Rules

1. The tenant (docker01) never shares guests, compose stacks, or bridges
   with anything else.
2. Never paste key contents into chats, docs, or commits. Paths only.
3. Cross-zone (.0.x ↔ .1.x) traffic goes through this workstation's
   firewalld — intra-zone forward is enabled for the public zone.
4. The NAS docker daemon restart loses manually-added port publishes —
   after any NAS reboot, restart docker once and re-check publishes.
5. `cargo` builds for estate crates use `/var/tmp/cargo-target`
   (`~/.cache/cargo-target` is purged hourly by systemd-tmpfiles).
6. The release pipeline: docker+cosign gate on `always()` (never on
   `success()` — continue-on-error matrix failures propagate through
   needs.result). The desktop targets are non-blocking.

## Compute offloading

Heavy cargo builds and test suites offload to hosting01 (R730, 32
threads): sync via git push+pull, run remotely, scp artifacts back. See
the global `~/.config/opencode/AGENTS.md` §Compute offloading for the
exact pattern and the exclusions.
