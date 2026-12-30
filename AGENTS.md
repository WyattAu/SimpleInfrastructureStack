# SimpleInfrastructureStack - agent instructions

Self-hosted infrastructure stack: TrueNAS SCALE NAS + Proxmox R730
(hosting01) + a workstation that routes between zones. Full audit:
`AUDIT-2026-11-27.md`. DR runbook: `REBUILD.md`. VM provisioning guide:
`ops/hosting/VM-DEPLOYMENT-GUIDE.md`.

## Devices & access

| Device | Address | Access |
|---|---|---|
| TrueNAS SCALE | 192.168.0.110 | `ssh -i ~/.ssh/id_ed25519_ferro_test truenas_admin@192.168.0.110` (passwordless sudo) |
| R730 / hosting01 PVE (zone A) | 192.168.0.120 | `ssh -i ~/.config/opencode/keys/hosting01-deploy-ed25519 root@192.168.0.120` |
| services01 (VM 165, ALL estate services) | 192.168.0.136 | same key, `wyatt@192.168.0.136` - docker stacks under `/opt/stacks` |
| docker01 (tenant VM 110) | 192.168.0.127 | same key, `wyatt@` |
| docker02 (staging VM 120) | 192.168.0.129 | same key, `wyatt@` |
| M710q board (sovereign zone, os-core host) | 192.168.1.191 | `ssh -i ~/.config/opencode/keys/hosting01-deploy-ed25519 wyatt@192.168.1.191` (ferro NAS key also works); distccd TCP 3632 - 4 slots (silicon-verified: i5-7400 4C/4T, no HT; ADR-0036 thermal ceiling); rust pinned 1.100.1 exact via rustup (DS-6 sync green 2026-12-19); sccache 0.19 + redis client; `offload-board.sh` targets it |
| sccache-redis (docker01 tenant VM) | 192.168.0.127:6379 | shared sccache cache backend (redis 7, 512MB allkeys-lru, no persistence); clients: workstation + M710q via `SCCACHE_REDIS`; no auth - VLAN-trust posture, same as distccd |
| tradebot (VM 130) | 192.168.0.113 | same key, `wyatt@` |
| gpu-lab (VM 150) | 192.168.0.131 | same key, `wyatt@` |
| Workstation (this machine) | 192.168.0.105 / 192.168.1.1 | inter-zone router: enp3s0 = 192.168.1.1/24, wlan0 = 192.168.0.105 |

## Keys & credentials (paths only - never paste contents)

- Estate deploy key (hosting01 root + all guests): `~/.config/opencode/keys/hosting01-deploy-ed25519`
- NAS SSH key: `~/.ssh/id_ed25519_ferro_test`
- PVE API token (terraform): `~/.config/opencode/keys/pve-hosting01-terraform`
- Forgejo API token: `~/.config/opencode/keys/forgejo-api`
- Cloudflare API token: `~/.config/opencode/keys/cloudflare-api-token`
- B2 offsite creds: `/mnt/pool_HDD_x2/infra/secrets/b2.env` on the NAS (0600)

## Services

| Service | URL |
|---|---|
| Forgejo (git + CI) | forgejo.wyattau.com / 192.168.0.136:3000 (services01), SSH :2222 |
| authbox (OIDC issuer) | 192.168.0.110:9005 (dogfood, still on NAS) |
| headscale (tailnet coord) | 192.168.0.136:8080 (services01) |
| VictoriaMetrics | 192.168.0.136:8428 (services01) |
| ferro (NAS dogfood) | 192.168.0.110:8081 |
| Tenant canary | docker02: smoke-files-ferro (prod-20261105) |

NOTE 2026-12-21: the NAS is **storage-only** (ZFS pool, restic backups,
shares). Every service runs on services01 (VM 165 on hosting01). If a
service seems missing on the NAS, that is expected: look on services01
first, and in `docs/plans/nas-services-migration.md` for its exact home.

## Push targets

- **Forgejo** (canonical forge, services01): `<https://forgejo.wyattau.com>` or ssh alias `forgejo` (→ 192.168.0.136:2222, user git). Pushes to Forgejo repos pass a repo-lease gate: `repo-lease acquire <repo> 240` (or use `ops/hosting/push-verified.sh`, which leases, pushes and verifies remote HEAD).
- **GitHub** (public mirror, org WyattAu): this infrastructure repo pushes here (`origin` = github.com/WyattAu/SimpleInfrastructureStack).

## Cloudflare tunnels

| Tunnel ID | Runner | Routes |
|---|---|---|
| 4efe9873 (infra-tunnel) | services01 container (VM 165, since Dec 21; NAS copy retired) | *.wyattau.com: ssh/git :2222, traefik/auth/forgejo/registry/grafana/prometheus/kuma/homepage → 192.168.0.136:443 |
| 93d2bd0a (local) | Workstation `/home/wyatt/.cloudflared/config.yml` | blocmarket.org + www + api.blocmarket.org → 127.0.0.1:4322/8090 |
| bd3d1153 | **UNKNOWN - not on any estate box** (workstation/TrueNAS/hosting01/docker01 eliminated; tradebot+gpu-lab powered off; suspected Render-side worker) | api.kingstonpeptides.com → the KP API (Render origin `kp-api-f0zd.onrender.com`) |

Rules learned 2026-11-29/30 (kp_ecom BF incident):

- The api.kingstonpeptides.com CF record (zone 590f1e3f…, record

  `7b833016835eb529e14da531f6976fac`) is a CNAME to
  `bd3d1153-….cfargotunnel.com` - a homelab-independent tunnel. When the
  LAN uplink flaps, api.* 530/1033s and the KP storefront PDPs 503
  (Worker SSR fetch), while the Render origin itself stays healthy.

- **Recovery recipe (proven)**: flip that CNAME to

  `kp-api-f0zd.onrender.com` (proxied) - works only AFTER
  `api.kingstonpeptides.com` is registered as a Render custom domain
  (Render 403s foreign Host headers otherwise). Revert = restore the
  bd3d1153 CNAME (the tunnel self-heals on uplink recovery).

- **Permanent cure**: register the custom domain in Render, then flip -

  removes TrueNAS/LAN from the production API path entirely.

- **CI forgejo path (updated 2026-12-05)**: the KP docker build fetches

  the engine from `<http://192.168.0.110:3000>` (TrueNAS direct, bypassing
  the tunnel's 100s pack-transfer timeout). The old inter-zone route
  (`192.168.1.0/24 via 192.168.0.105`, workstation as NAT router) is
  REMOVED - TrueNAS now lives on zone A (192.168.0.110) and CI reaches
  forgejo directly over the same L2. The workstation no longer routes
  or NATs any production traffic.

- Concurrent vitest runs on one repo share `node_modules/.vite`; a

  stale transform can serve OLD module code (diagnosed as "impossible"
  test failures). Re-run after the other session drains before
  treating a failure as a regression.

## hosting01 network resilience (bond0, 2026-12-05)

- bond0 = nic0 (primary) + nic1 (wired backup, needs cable) +

  wlp134s0 (WiFi tertiary), active-backup, ARP monitoring
  (1s probe to 192.168.0.1) instead of miimon - detects "up but
  dead" paths (WiFi associated but AP dead). vmbr0 sits on bond0;
  the 192.168.1.0/24 static route is untouched.

- WiFi association: `wpa_supplicant@wlp134s0` (enabled) reads

  `/etc/wpa_supplicant/wpa_supplicant-wlp134s0.conf`. The old
  `wlp134s0-dhcp.service` is DISABLED - nothing holds an IP on the
  WiFi slave; the bond owns L3 via vmbr0.

- Lessons baked in: (1) ifupdown2's bond module accepts

  `bond-arp-interval` in the file but silently never writes it at
  ifup - the file carries `post-up` sysfs lines instead (the
  authoritative ARP config). (2) Never edit `bonding/slaves` via
  sysfs while the bond is up (EPERM) - ifdown/ifup with the bond
  down is the supported path. (3) Enslaving a WiFi slave requires
  it DOWN first (wpa killed → down → bounce → wpa restart).

- Forced-failover proof 2026-12-05: active slave flipped nic0 →

  wlp → nic0 with 0% packet loss observed from the workstation
  (40/40 pings); kernel: "making wlp134s0 the new active one".
  Physical cable pulls now fail over via the ARP monitor.

- vmbr1 (10.10.10.1/24, `bridge-ports none`) is the internal

  bridge for docker01/docker02 net1 - it was silently dropped from
  /etc/network/interfaces during the wifi-bond change (file was
  replaced from a partial read) and had to be restored. RULE:
  never replace interfaces files wholesale - diff against all
  backups first; bridge bounces detach VM taps (ifupdown2 sweeps
  all ports on ifdown and re-adds only config ports), so after any
  vmbr0 bounce verify `brctl show` still lists every tap.

- docker02's SSH host keys rotated at the Dec 3 startall (template

  quirk); the workstation entry was re-pinned via the hypervisor
  trusted path (`qm guest exec 120`). runner01 used to share the
  TEMPLATE's host key (`root@template-build`) - regenerated Dec 5
  (`root@runner01`) and re-pinned; bake `ssh-keygen -A` regen into
  template builds or first-boot for future clones.

- Ledger stack (docker02:/home/wyatt/ledger) is LIVE: .env (600)

  carries LEDGER_DB_PASSWORD/LEDGER_WEBHOOK_SECRET; compose is
  parametrized from it; ledger-api on :8000 serves trial-balance.
  Audit gap noted: no container-health alert exists - ledger-api
  crash-looped ~17h unnoticed. cadvisor is deployed on docker01/02;
  a vmalert rule on container restarts is the missing piece.

## CI runners

Forgejo runners ×2 on the NAS are LEGACY (stopped 2026-12-21); the active
fleet is on CachyOS (`sis-rust`, `ubuntu-latest` →
`catthehacker/ubuntu:act-latest`, `docker-host` labels) plus one runner on
this workstation. They poll forgejo on services01 now. The act_runner's
actions layer fails jobs at container
setup - workflows here use plain git, not actions/checkout (see
KP/kp_ecom ci-v2 and janus/janus_docs for the pattern).
(2026-12-15: the actions layer is VERIFIED on the hosting01-kit runner

- forgejo-runner v13.3.0 + docker-ce >=29; node24 JS actions fail with

read ENOTCONN under docker <=26. Kit CI contract: ADR-0023 / ADR-0035,
tag kit-fj-v1. The NAS runners above remain plain-git pending the same
docker upgrade.)

## Rules

1. The tenant (docker01) never shares guests, compose stacks, or bridges

   with anything else.

2. Never paste key contents into chats, docs, or commits. Paths only.
3. Cross-zone (.0.x ↔ .1.x) traffic goes through this workstation's

   firewalld - intra-zone forward is enabled for the public zone.

4. The NAS docker daemon restart loses manually-added port publishes -

   after any NAS reboot, restart docker once and re-check publishes.

5. `cargo` builds for estate crates use `/var/tmp/cargo-target`

   (`~/.cache/cargo-target` is purged hourly by systemd-tmpfiles).

6. The release pipeline: docker+cosign gate on `always()` (never on

   `success()` - continue-on-error matrix failures propagate through
   needs.result). The desktop targets are non-blocking.

## Compute offloading

Heavy cargo builds and test suites offload to hosting01 (R730, 32
threads): sync via git push+pull, run remotely, scp artifacts back. See
the global `~/.config/opencode/AGENTS.md` §Compute offloading for the
exact pattern and the exclusions.

## Where the truth lives

| Concern | File |
|---|---|
| Latest estate audit | `AUDIT-2026-12-05.md` |
| Pattern adoption record | `PATTERN_ADOPTION.md` |
| Rebuild procedure | `REBUILD.md` |
| Architecture and agent docs | `docs/` |
| Fleet scripts | `scripts/` |
| Policy files | `policies/` |
