# TrueNAS incident 2026-12-14: apps pool at 100% - forge + CI outage

- Host: truenas (192.168.0.110), pool_HDD_x2 (928G HDD mirror)
- Window: first stack churn ~21:00 Dec-13; hard outage 03:45-05:50 Dec-14
- Status: services restored by emergency levers; root-cause cleanup pending a founder retention decision

## Chain of failure

1. `pool_HDD_x2` reached 96% capacity (900G/928G). ZFS reserved the slop

   margin (`spa_slop_shift=5` ≈ 3%) -> userspace saw `ENOSPC` while 28G
   physically remained.

2. Every ix-apps container wrote against ENOSPC: stacks restarted in

   waves (observed 21:00, 21:47, 03:45-04:09 windows). Forgejo's
   postgres died (exit 1) and refused to start (`no space left on
   device` creating its overlay).

3. Forgejo app up but DB-down -> all git/API traffic hung (500/502/524

   over Cloudflare; LAN hangs). CI runners crash-looped 22× through the
   forge downtime (their `Declare` dials the forge at boot) and stayed
   stuck after recovery - manual `docker restart` needed twice.

4. Post-recovery, docker's network bookkeeping was corrupted: the

   postgres endpoint existed in metadata but had no kernel veth (ARP
   incomplete, "no route to host" from every container). Fixed by a full
   docker daemon restart (live-restore is OFF - ~62 containers bounced,
   ~3 min).

5. A half-failed `docker builder prune` (it errored on the full disk

   mid-run) deleted layer dirs while failing to persist the metadata ->
   metadata referenced missing paths ("invalid output path: stat
   .../overlay2/... no such file"). Completed by `docker system prune
   -a -f` once space existed.

## Emergency levers applied (reversible, documented)

- `echo 6 > /sys/module/zfs/parameters/spa_slop_shift` - lowers the ZFS

  slop reservation from 3.1% to 1.5%, releasing ~13G for writes
  immediately. **Must revert to 5 after real cleanup.** Currently still 6.

- `docker restart forgejo-runner forgejo-runner-2` (×2), then daemon

  restart, then postgres restart + network disconnect/connect.

- `docker system prune -a -f` - removed CI build caches, dangling and

  unused images (the kp-api CI image pile-up). Running containers'
  images untouched.

## Pool composition (why it filled - founder decision needed)

| Dataset | Used | Note |
|---|---|---|
| `vzdump` | 185G | Proxmox backup dumps |
| `wyattdesk-backups` | 148G | workstation backups |
| `tank/datasources/sis/backups` | 170G | appdata backups |
| `ix-apps` (docker) | 151G | apps + CI runner build caches |
| rest | ~250G | system/users |

All four big datasets are backup/artifact classes. The retention call is
founder-lane: which rotation to prune, then `spa_slop_shift` back to 5.

## Addendum (08:5x UTC): the deeper layer

After the daemon restart, a SECOND failure layer surfaced: **the TrueNAS
middleware (`middlewared`) has `DockerNetworkService.interfaces_mapping()`
timing out against the docker API continuously since 06:56** (60s read
timeouts, repeating). Container-to-container traffic is blocked network-
wide (every container's host-side veth vanishes after creation; kernel
log shows steady veth unregister churn - a reconcile loop fighting a
wedged daemon). The host itself reaches containers fine; east-west does
not.

The remaining fix is a middleware + docker co-restart (`systemctl
restart middlewared` then docker, or a TrueNAS reboot) - an
apps-subsystem-wide intervention left for the founder. Note the dev
forge is the main casualty; the customer-facing storefront runs on
Render and was unaffected throughout.

## Addendum 2 (2026-12-17): two more findings from the recovery

- **The evergreen image registry rotates GHCR tags.** The operations

  stack's compose file pins `postgres:17-alpine`; the registry now
  serves only `17.10` - `compose up` failed with `manifest unknown`.
  Fixed locally by re-tagging the local image (`docker tag ...17.10
  ...:17-alpine`). Rule for evergreen-pinned stacks: compose files
  should pin the digest or an existing tag, and the registry's rotation
  policy must keep N-1 tags alive.

- **Docker endpoint creation is broken host-wide on this daemon**: new

  endpoints get no IP (IPAM allocates, the kernel veth never materializes
  or loses its addresses); `container inspect` shows empty IPAddress
  while the container's own eth0 has none. Survives daemon restarts.
  Only a host reboot clears it - pending founder action.

## Standing risks / follow-ups

- The runners have no watchdog: any forge restart can leave them

  crash-looping indefinitely (ADR-0013 in janus_docs documents the
  pattern). **DONE 2026-12-17**: the watchdog is live as root cron
  (`*/5 * * * *` -> `~/forge-runner-watchdog.sh` on truenas) - stuck
  `Restarting` runners restart automatically; log at
  `~/forge-runner-watchdog.log`.

- forgejo's API-token auth path hung post-recovery while SSH-key auth

  worked; tokens and SSH keys are independent credential paths - if one
  breaks, use the other. Worth re-testing the token path after the DB
  has been quiet for an hour.

- The docker daemon has `live-restore: false`; every daemon restart

  bounces all ~62 containers. Consider enabling live-restore on this
  host.

- `df` on a ZFS dataset at the slop threshold shows `AVAIL 0` with

  `CAP 96%` - treat 95%+ as the real alarm line, not 100%.
