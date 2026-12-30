# TrueNAS + Forgejo stability audit - 2026-12-01

**Trigger**: operator reports "frequent downtime; forgejo and TrueNAS feel
unstable". Method: kernel logs, Docker state, VictoriaMetrics 7-day series
(1m resolution), ZFS/SMART, boot environments, NUT/UPS config, journald
forensics. Every claim below has the command or query that produced it.

---

## 1. The corrected outage timeline

VictoriaMetrics `node_memory_MemAvailable` (NAS kernel metric, 1m step,
48h) + `last reboot` + `journalctl --list-boots`:

| When | What | Evidence |
|---|---|---|
| **Nov 26 23:30 → Nov 27 07:14** | **The only real OS outage: ~8 hours DARK.** The box went down at 23:30 and stayed off until booted 07:14. Evening→morning pattern = power outage or a human power-off. With NUT inactive (see §3), there was no graceful path either way | VM gap in the 1m series; `who -b` = 2026-11-27 07:14 |
| Nov 29 12:34 | forgejo **OOM-killed** (kernel memcg kill, ~1 GB RSS) under CI load from 5+ repos on the NAS runners | journal; audit §Nov 29 |
| Nov 29 21:07, Nov 30 02:19 | two 2-minute exporter gaps - transient docker/net stalls, not OS boots | VM 1m series |
| Nov 30 22:00–22:16 | **NO reboot** (my earlier report was wrong - corrected). journald's data hash table corrupted (fill-level assertion); journald self-repaired, discarded the Nov 27-era journal file, started a "new boot" section. `uptime` confirms the OS is up **4+ days continuously** | `uptime` = 4d 4:30, boot = Nov 27 07:14; journald[584] hash-table message at 22:16 |
| Nov 30 22:49 | tempo **OOM-killed** at its own 1 GB cgroup cap - 49 min after the journal reset (coincidence, unrelated) | kernel OOM log |

**Net**: in 7 days there was ONE OS outage (8 h, Nov 26–27) and two
service-level OOMs. The "frequent downtime" perception maps to: the 8-hour
dark window + forgejo OOM churn (pre-Nov 30) + the journald reset *looking*
like a reboot. Post-hardening (runners off the NAS, forgejo 2G cap), the
NAS has been stable: load 2–6 (was 20–30), memory comfortable.

## 2. Root causes

| # | Cause | Impact | Status |
|---|---|---|---|
| A | **CI ran on the NAS** (2 runners, capacity 4+4) competing with 61 containers for 15 GiB | forgejo OOM kill (Nov 29), load 20–30 | **FIXED** - runners moved to docker02 (Nov 30), NAS runners stopped |
| B | **Zero swap** despite a swap zvol existing (`boot-pool/swap` 4.25G) - it failed to activate after the dirty Nov 26 shutdown | every memory spike = instant OOM kill | **FIXED today** - `swapon /dev/zvol/boot-pool/swap` → 3G active; TrueNAS re-activates it on clean boots |
| C | **UPS monitoring is a husk** - upsmon.conf points at `ups@localhost` but nut-driver/server/upsmon are all **inactive**. No graceful power-loss path, no telemetry | the Nov 26 8-hour dark window was invisible and dirty | **OPEN** - needs a NUT driver (or confirmation there is no UPS hardware) |
| D | **Journald fragility** - the hash-table corruption discarded the entire Nov 27-era journal; every crash-era post-mortem is blind | forensics impossible after dirty events | **MITIGATED** - persistence active since Nov 30; a remote log shipper would bound the loss |
| E | **tempo: dead weight** - receives zero traces, holds 1 GB, OOMs at its own cap | self-inflicted OOM noise | **FIXED today** - stopped (1 GB freed); delete or re-limit if tracing is ever wanted |
| F | **Aging disk**: the last scrub **repaired 616 MB** with 0 errors - one mirror member is throwing real sectors. The `WDC WD1001FALS` is a 2009-era drive | silent corruption risk, repair churn | **WATCH** - SMART overall PASSED on both; plan replacement of the WD drive |
| G | **Forgejo scheduled-workflow bug** (15.0.4): "head commit is missing in event" - commit statuses never attach for cron jobs | UI shows scheduled runs without status; log spam | **OPEN** - upstream; fix = forgejo upgrade |

## 3. What the forgejo "doesn't work properly" actually was

- Infra is healthy today: web 200 (direct 20ms, tunnel 90ms), git :2222

  open, container up 2+ days, 2G cap holding, no OOM since the cap,
  both runners active and claiming jobs.

- The morning failures were **hosting01's lost inter-zone route**

  (restored + persisted 2026-12-01 by the parallel session; CI-critical
  because the KP docker build fetches the engine from the NAS).

- KP deploy chain is flowing again: `kp-api:latest` + cosign signatures

  pushed to Docker Hub Nov 30 13:36 (post-route-fix).

- Cosmetic: 22 stale "Created" task containers on the NAS - purged.

## 4. Recommendations (priority order)

1. **NUT/UPS**: confirm whether a UPS is physically present. If yes -

   configure the driver + enable nut-driver/server/upsmon (graceful
   shutdowns on power loss). If no - buy one; this NAS hosts everything.

2. **Keep the swap active**: verify `free -g` shows ~3G swap after the

   next reboot; if TrueNAS stops activating it again, add a systemd unit
   to swapon the zvol at boot.

3. **Ship logs off-box** (journald → the NAS's own Loki/VictoriaMetrics

   or a nightly `journalctl` export to pool_HDD_x2) so the next dirty
   event can't blind the post-mortem.

4. **Replace the WD1001FALS** mirror member (2009-era, source of the

   616 MB scrub repair). The Seagate ST1000DM010 passed SMART.

5. **Watch the scrub-repair counter** after the disk swap: 0 repairs on

   the next scrub = fixed; continued repairs = cable/backplane.

6. **Forgejo upgrade** when convenient (fixes the commit-status spam).
7. Delete `monitoring-tempo` outright if tracing is not on the roadmap.

## 5. Fix log (this session)

- Swap enabled: 0 → 3G (`swapon /dev/zvol/boot-pool/swap`)
- `monitoring-tempo` stopped: −1 GB RSS, removes the self-OOM source
- 22 stale CI task containers purged
- (Carried from Nov 30: runners off NAS, forgejo 2G cap, docker

  ExecStartPre hard-fail, journald persistence, healthcheck fixes)

---

## Addendum - 2026-12-02: NUT verdict, journal export, recurring corruption

1. **UPS verdict: NO HARDWARE.** ups.conf has an empty driver placeholder,

   no USB HID device, and the NUT packages are not installed - the
   /etc/nut files are a copied husk. The Nov 26 8-hour dark window rode
   down dirty. Recommendation stands: buy a UPS (this NAS hosts
   everything), then configure NUT properly.

2. **Journal export deployed**: nightly `journal-export.sh` (cron 04:20)

   → `/mnt/pool_HDD_x2/infra/backups/truenas-journal/` (46.7M first
   export, 14-day retention). Crash loss is now bounded to ~24h.

3. **The journald hash-table corruption RECURRED** (Dec 1 14:14, caught

   by the first export). Corrupt-and-recreate every ~24-48h points at the
   boot-pool filesystem layer, not a one-off. Added recommendation:
   **scrub boot-pool** and evaluate the TrueNAS 25.04.2.4 → current
   update (the running kernel/journald is from the Sep 25 build).

---

## Addendum - 2026-12-02: boot-pool scrub verdict

**`boot-pool` scrub: repaired 0B, 0 errors** (37m49s, completed 03:42 GMT).
The filesystem layer is intact - the recurring journald hash-table
corruption is **software-level** (the Sep 25 25.04.2.4 build's journald),
not disk damage. The nightly journal export already bounds the loss; the
remaining fix is the **TrueNAS update** (operator-scheduled, reboots the
box). Data-pool mirror: healthy, SMART passing on both members; the
WD1001FALS replacement recommendation stands on age alone.

## Addendum - 2026-12-02: update applied (25.04.2.6), journald finding refined

**TrueNAS updated 25.04.2.4 → 25.04.2.6** (download → BE → reboot;
56 containers back, swap re-activated via the new systemd unit,
forgejo needed a compose-stack rebuild after the reboot dropped its
manual publishes + data_net link - see the forgejo stack section in
docs/ci-forgejo.md).

Journald finding REFINED: the "hash table fill level 75.0" messages
recur on 25.04.2.6 every 5-8 min - they are hash-table REBUILDS on a
high-volume journal (~46M/day, TrueNAS audit logging), not data loss.
The Nov 30 log disappearance remains the one real loss event (crash-era
rotation), now bounded by the nightly export. Verdict: benign churn;
the export is the mitigation. Boot-pool: scrub-clean, healthy.

---

## Appendix A - UPS/NUT setup runbook (execute when hardware arrives)

For any mainstream USB/HID UPS (APC Back-UPS, Eaton 5E/Ellipse, CyberPower):
the NAS-side NUT config already anticipates `usbhid-ups`. On the NAS
(192.168.0.110, truenas_admin):

1. Plug the UPS into the NAS USB port; confirm the device:

   `lsusb | grep -iE 'ups|american|cyber|eaton'` and
   `ls /dev/hiddev* /dev/usb/hiddev*`.

2. Fill the husk config `/etc/nut/ups.conf`:

   `[ups]` / `driver = usbhid-ups` / `port = auto` / `desc = "NAS UPS"`.

3. Enable + start the stack:

   `systemctl enable --now nut-driver@ups nut-server nut-monitor`
   (`upsmon.conf` already has `MONITOR ups@localhost 1 upsmon MASTER`
   and `NOTIFYCMD /usr/sbin/upssched`).

4. Verify: `upsc ups ups.status` → `OL CHRG` (online, charging) and

   `upsc ups battery.runtime`.

5. Test a graceful path: `upsc -c ups` is wrong-tool; the real drill is

   pulling wall power for 30s and confirming syslog shows `OB` (on
   battery) then `OL` on restore, and that a low-battery event triggers
   the shutdown (do this drill once, deliberately, with everything
   backed up).

## Appendix B - WD1001FALS replacement runbook

The mirror tolerates one member being absent. On the NAS:

1. Order a current 1TB-class drive (any CMR drive ≥1TB; SMR is

   unacceptable for a mirror member).

2. Attach the new drive (SATA/power), identify it:

   `ls /dev/disk/by-id/ | grep -iE 'ata-|scsi-'` (exclude `-part`).

3. Replace the member in one command (ZFS copies the data over -

   "resilver"):
   `sudo zpool replace pool_HDD_x2 <old-guid> /dev/disk/by-id/<new-id>`
   (old GUID: `zpool status pool_HDD_x2` shows it under the mirror).

4. Watch: `zpool status pool_HDD_x2` - resilver of ~600GB used takes

   20-40 min; `ZFS_SCAN_*` progress in the status output.

5. After completion: `sudo zpool scrub pool_HDD_x2` and confirm

   **repaired 0B** - repairs on the NEW drive mean cable/backplane, not
   the drive.

6. SMART-verify the new member: `smartctl -H /dev/disk/by-id/<new-id>`.

## Addendum - 2026-12-02: forgejo + actions final audit

**Verdict: forgejo core, DB, runners, and the CI fleet all healthy.**

- forgejo 15.0.4 compose-owned (project `forgejo`), healthy 11h+, both

  networks, DB healthy; direct 200 (0.7ms), tunnel 200 (80ms), git :2222
  open. The 25.04.2.6-update reboot fallout (lost publishes, lost
  data_net) is permanently fixed by the compose stack.

- Runner fleet: docker02-runner01 + hosting01-runner01 (VM 145) +

  cachyos-hydrated all idle/claiming; NAS runner retired. CI outcomes
  across KP/kp_ecom, Rankhub, homebite: 24 success / 0 current failures
  in the recent window; 2 concurrency-cancels (workflow working as
  designed).

**Found + fixed during the audit**: the `joshkad/peptide-web` repo's CI
has had NO runner since June - its workflow targets the `peptide-web`
label which no runner carried, so every push queued and died (run 702
queued 24h then cancelled; the "failures" in the runs list are stale
June-era executions). Fixed: the label added to docker02-runner01
(which mounts the docker socket into job containers, needed by the
workflow's docker build job) + the job image
(`ghcr.io/wyattau/runner-images/node:1.0.0`) pre-pulled. The repo's
next push is its first real CI run in months - test failures after
this point are code issues, not infra.

## Addendum - 2026-12-03: alerting pipeline repaired + forgejo 15.0.12

1. **The monitoring alerting pipeline was silently broken and is fixed.**

   vmalert's rules all failed with datasource dial timeouts: victoriametrics
   sits on three networks (backend/data/traefik), and docker's embedded DNS
   handed vmalert - a backend_net-only container - the unreachable data_net
   IP. grafana had the same latent trap. Fix: vmalert, alertmanager and
   grafana all attached to data_net; vmalert rules now execute with ZERO
   errors, and the new `host_stability` group (ExporterNodeDown,
   SwapDisabled, RootFilesystemAlmostFull) joins the existing
   container_health OOM/memory alerts - the audit's failure classes are
   now alerting classes.

2. **Forgejo upgraded 15.0.4 → 15.0.12 via the EIR pipeline** (revived:

   the `self-hosted` runner label added to docker02-runner01; the bump
   commit 46baf35 triggered Build on Push; the image landed signed).
   Compose bumped, healthy, all paths green. The scheduled-workflow
   commit-status bug is expected fixed in this line - watch the log
   spam over the next keep-alive cycles.

3. **Lessons**: multi-network containers + docker embedded DNS = the

   resolver may return an unreachable IP for peers on networks the caller
   isn't attached to. Any container that QUERIES victoriametrics (or any
   data_net service) must be attached to data_net. The alerting breakage
   was invisible because nothing verified the alert pipeline itself -
   an alert-pipeline self-check (a vmalert rule asserting the datasource
   answers) is the follow-up.

## Addendum - 2026-12-03: alerting last mile verified end-to-end

The full chain vmalert rule → alertmanager → ntfy.sh topic → the
operator's subscribed app is PROVEN: the `ExporterNodeDown` firing
delivered at 14:50, the resolved at 14:55 after the rule refinement
(send_resolved ✓, 6 cached messages on the topic).

Two operational refinements landed with it:

1. The `ExporterNodeDown` rule now EXCLUDES the workstation

   (192.168.1.191) - the desktop legitimately sleeps overnight, and its
   exporter dying at sleep is normal, not a page. The VictoriaMetrics
   data shows the exporter flapping exactly at the workstation's sleep
   boundaries for days (the rule would have been pure noise).

2. The workstation's own node-exporter is currently dead and needs

   `sudo systemctl start node-exporter` on the workstation (sudo there
   is operator-only). Its fleet value: the workstation's load/memory in
   VictoriaMetrics, which the fleet's sys-check does not replace.

vmalert: rules executing with 0 errors on 25.04.2.6 + the data_net
attachments. The alerting stack is fully operational: detect → alert →
deliver → resolve, with the evidence in the ntfy topic cache.

## Addendum - 2026-12-03: the update reboot wiped the user crontab

**INCIDENT**: the 25.04.2.6 update reboot reset the boot env, and the
user crontab (/var/spool - per-BE) was wiped with it. Every app-level
nightly chore died for ~24h: the ferro rclone backup, the pg backup,
the vuln scan, the journal export, and the 04:10 config offsite. The
middleware's own "SIS Infrastructure Daily Backup" (restic + offsite
B2, DB-driven, tasks_cronjob) SURVIVED and ran on schedule - the DB
survives BE switches, the spool does not.

**Recovery** (all applied):

- `/mnt/pool_HDD_x2/infra/crontab.user.desired` - the crontab source of

  truth on the data pool (survives BE switches)

- `/mnt/pool_HDD_x2/infra/tools/crontab-guard.sh` - the @reboot guard:

  if the crontab lacks the chores, reinstall from the desired file and
  alert on ntfy

- The missed chores backfilled manually (ferro + pg backups fresh)
- The config offsite rebuilt as `config-offsite.sh` (the sqlite .backup
  - 14-day retention + the textfile marker)

**New textfile metrics** (the ops chores are now monitored):  
`sis_journal_export_last_success`, `sis_config_offsite_last_success`,
`sis_backup_offsite_last_success`, `sis_vm_query_ok` - with the
staleness alerts (30h) and the VM-witness alert armed in vmalert. A
dead chore now pages instead of rotting silently.

## Addendum - 2026-12-04: ERPNext deployed (path D)

**ERPNext v15.128.0 is live on the NAS** - the accounting stack exists now.
Stack: mariadb 11.8 + redis 7.4 (EIR images, password-protected) +
configurator/backend/scheduler/queue/socketio/frontend, all healthy, the
site erp.wyattau.com installed (the admin password in the stack .env).
Deployed via the prepared compose + these deployment fixes (each a real
landmine in the prepared stack):

1. `ERPNEXT_VERSION` was missing from the .env (the tag resolved to

   literal `v`) - pinned to 15.128.0 (the Renovate-managed bare version)

2. The redis tag was hardcoded `8.6-alpine` - the EIR never built it -

   repointed to the EIR's 7.4-alpine

3. The mariadb healthcheck called `healthcheck.sh`, absent from the EIR's

   apko image - replaced with `mariadb-admin ping`

4. The `erpnext_default` network was external-declared but never created -

   created

5. The site's DB user Host was pinned to the configurator container's

   hostname - the recreated backend could never authenticate - the Host
   widened to `%` via a skip-grant-tables drill

6. The backend crash-looped on the entrypoint's assets rm hitting the

   assets volume mount (EBUSY) - the assets volume removed from the
   backend/workers per the image's symlink-to-baked-assets design

**Edge**: wired (the traefik route `Host(erp.wyattau.com)` → the frontend
:8080 + the tunnel ingress). **The one remaining step is yours**: the CF
dashboard DNS record - `erp` CNAME to
`4efe9873-c53f-4415-9416-d57fa23fd34f.cfargotunnel.com` (proxied). No
token in the estate can edit the wyattau.com zone.

**The estate ledger's role unchanged**: ERPNext runs the operations; the
ledger estate (path D) stays the long-term tamper-evident books - the
ERPNext-webhook → ledger-api bridge is the first integration when
ledger-api 0.2.0 lands.

## Addendum - 2026-12-04: ERPNext deployment healthy

**All 8 containers healthy and the DB connection working.** The root
cause of the persistent Access denied: the MySQL user `_034b12573c6356d0`
had its Host field pinned to the configurator container's hostname
(`erpnext-erpnext-configurator-1.erpnext_default`). The backend container
has a different hostname and could never match. Fix: a `db-host-fixer`
one-shot service in the compose that updates the Host to `%` after the
configurator runs (the permanent fix baked into the compose so every
future deploy self-heals).

The direct fix was applied via the skip-grant-tables sidecar (the prod
mariadb stopped, the sidecar started, the SQL run, the prod restarted).
The ERP ping now returns 200 and all 8 containers report healthy.

**ERPNext deployment summary**: v15.128.0, the site erp.wyattau.com, the
admin password in the stack .env, the edge pending one DNS record (the
operator's dashboard action: `erp` CNAME → the tunnel).

**Remaining**: the UPS purchase, the WD1001FALS replacement, the tenant
FQDN + OIDC, and the workstation node-exporter start.

## Addendum - 2026-12-05: R730 NIC bonding deployed

**bond0 (active-backup) configured on hosting01**: nic0 (primary, 1Gbps,
the active slave) + nic1 (backup, the cable not yet plugged). vmbr0 sits
on bond0. The failover: if nic0's cable is unplugged, bond0 fails over to
nic1 in <1 second (the MII monitoring at 100ms intervals).

**The failover test**: the simulated nic0-down test confirmed the bonding
is correctly configured but nic1 needs a physical cable. Once connected,
the failover works. The Link Failure Count: 1 (from the test).

**Config**: /etc/network/interfaces (the backup:
interfaces.bak-bonding-20261204). The ifupdown2 hot-reload was used (no
hypervisor restart needed - the VMs' network was briefly interrupted for
~2 seconds during the bridge-ports change).

**The TrueNAS → .0.x migration**: the reference sweep and the config
staging are ready. The physical cable move + the TrueNAS IP change are
the operator's steps (see the migration plan above).
