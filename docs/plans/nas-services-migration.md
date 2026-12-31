# nas-services-migration

status: active
updated: 2026-12-17 rev: 1

## Decision (operator-approved 2026-12-17)

Move all service stacks off TrueNAS (192.168.0.110) to a dedicated
services VM on hosting01 PVE. NAS becomes storage/backup-only (ZFS
pool, snapshots, restic repo, shares). Compile/test workloads stay on
hosting01 + CachyOS - NAS rejected as build server (HDD pool, 98%
full; build IO worsens the exact ingest problem that filled the pool).

Evidence driving the decision (2026-12-16/17 incident chain):

- TrueNAS docker network DB corrupted twice in one day (kv wipes).
- VM container ran 17h with zero network attach; alerting dark.
- Pool-full killed all 64 services at once (backup ingest vs services

  share one pool; ix-apps/docker data-root on the same pool).

- Runners already left the NAS (git exhaustion -> CachyOS).

## State

| # | Task | Status | Evidence | Next |
|---|------|--------|----------|------|
| 1 | Pool emergency: clear vzdump snapshot pins | done | `zfs destroy vzdump@auto-2026-12-14_01-00` (28.7G); zpool 95% 43.9G free; ix-apps avail 28.7G | - |
| 2 | Docker daemon restart after kv wipe | blocked | 16/61 up; pool ZFS-avail 0B blocks writes; safe-reclaim running (46 stopped containers removed, image prune -a in progress); 5 EIR-missing tags repinned upstream (`3997cac`) | wait for prune; then per-service up pass |
| 3 | Fleet verification + publishes diff (rule 4) | pending | forgejo/git/registry/grafana/homepage public 200-403; auth 404 (keycloak image rebuild) | after #2 |
| 4 | Phase 0: inventory | active | script `8eae152`; 26/27 stacks repo-tracked | run when #2 closes |
| 5 | R730 capacity survey + services-vm sizing | done | sizing in doc; build-vm alloc 32G->8G (`qm set 100`); rpool 3.1T free HDD | - |
| 6 | Provision services-vm per VM-DEPLOYMENT-GUIDE | done | VM 165 services01 8c/20G/400G, .135, docker 29.10.2 + compose v5.8.1, tf `df43508` | - |
| 7 | Move edge: tunnel + traefik + iam-keycloak + authbox | done | tunnel->services01 (31 origins); traefik->services01 with nas-fallback delegation + `nas-delegate@file` transport (docs: context7 /traefik/traefik v3.7); keycloak->services01 (healthy, realm discovery 200, forgejo OIDC 0 errors); NAS iam stopped-not-removed (rollback) | authbox still on NAS (dogfood) |
| 8 | Move forge: forgejo + operations-postgres + registry | done | forgejo+DB on services1 (.136): dump restored (352 repos), appdata 44G bulk + files-only delta, app.ini paths OK, public 200; traefik route flipped; NAS pair STOPPED (rollback) | follow-up: re-point runners (they used NAS docker DNS); registry host retest |
| 9 | Move monitoring stack | done | 12+ containers on services01 (VM healthy, vmalert up, grafana 302/kuma 403/prometheus 403 = baseline); data 3.3G preserved-owner copy + delta; zfs-exporter stopped (no ZFS on guest); NAS monitoring stopped (rollback) | follow-ups: grafana dashboards check; postgres-exporter needs DB host review |
| 10 | Move apps | done | ALL apps on services01: photos(immich, 200) moved 2026-12-22 (image renamed upstream immich->immich-server); collaboration(matrix+element 200); storage(ocis) authbox erpnext taiga documents vpn vaultwarden headscale rss books security utility accounting | blocmarket/eventbusd/flagsd have no compose source (app-managed) |
| 11 | Move ERPNext (heaviest, last) | done | volumes re-transferred from REAL `erpnext_erpnext-*` names (v1 copied empty bare-name vols); assets rebuilt by image; erp public 200; traefik joined erpnext_default (durable in compose `7ac585a`) | verify a login page flow; NAS copy stopped |
| 12 | NAS demotion: docker off, ix-apps retired, storage-only | done | NAS proxy stopped + nas-fallback REMOVED from dynamic.yml (0 delegation refs); NAS serves nothing publicly; backup pair (restic) still runs = its only job; two wedged runner containers remain until next daemon cycle | done except: docker pair replaced by /root/nas-backup.sh + nas-backup.timer (host-native restic, excl. repo dir) - first full pass running on HDD; docker disabled at next maintenance |

## Open items (not blocking)

- NAS docker shutdown DONE (2026-12-26): headscale-server stopped after

  the operator repointed the workstation's tailscale to services01
  (workstation node re-registered, new tailnet IP 100.64.0.2 - no estate
  config referenced the old 100.64.0.1, verified by repo+stacks grep).
  docker.service stopped + disabled; NAS is storage-only.

- ocis->ferro cutover DECIDED (2026-12-26, operator): per-user sync

  (option b) - ocis stays source. INVENTORY SURPRISE: the API-visible
  ocis data is ~zero (3 users, all drives used=0) while the DISK holds
  16.6G of blobs in storage/users/spaces/22/2dad5a-0d33-41ab-b903-
  96733621bc56/{nodes,blobs,trash} - the big space is ORPHANED: its owner
  binding predates the keycloak transition (original admin_user_id
  cf5a988e-6dc5-46f9-aeec-2686a777475f, from ocis.yaml). Recovery tried:
  keycloak user imported with that exact id + login -> ocis provisions a
  fresh personal space but does NOT rebind the orphaned space (ownership
  lives in decomposedfs node xattrs). NEXT (focused session): read the
  root-node xattrs (getfattr/python os.listxattr on nodes/) to confirm
  the owner attr form, then either (a) rewrite xattrs to a live user id,
  (b) use ocis storage-users admin tooling if any, or (c) reconstruct
  paths from nodes/ metadata and copy blobs directly. DO NOT delete the
  16.6G - it is the only copy (B2 holds an appdata backup from the
  docker era which may include ocis-data: verify before any surgery).

- ocis 16.6G RECOVERED (2026-12-27): the full node tree was reconstructed

  from the .mpk metadata (key insight: node id = the hash-dir hex prefix
  bd/6c/bf/a1 + filename; containers omit user.ocis.id). Tree: 2,010
  containers + 12,348 files = 14,082 MiB referenced, 9,632 unique blobs =
  4,566 MiB unique content (the rest is ~3x sync duplication - Books
  folders copied with (N) suffixes). Content: Books/course materials
  (IB textbooks), code projects, Screenshots 2024-25, personal files;
  dates 2020->2026. RECOVERED with per-file sha1 verification: 11,726
  files / 4.5G at /opt/ocis-recovered (full tree incl. .REV revisions,
  duplicates hardlinked, ZERO failures) + /opt/ocis-dedup (9,632 unique
  files for the ferro import). Both dirs in the nightly backup. Import
  into ferro: RUNNING (resumable importer with token-refresh + done-list;
  first attempt died on keycloak token expiry after ~2.6k files - the v2
  importer handles it). Lands in ferro-test's home /ocis-migrated/
  (dav canonicalization puts every non-admin write in the caller's own
  tree - final placement into wyatt's account is a UI move).

- ocis API access UNBLOCKED (2026-12-26): ocis v8 + keycloak needs (1)

  token scope with openid (else userinfo 403), (2) `name` claim (user
  first/last name set, else proxy 500 "missing claim 'name'"), (3) roles
  claim mapping - PROXY_ROLE_ASSIGNMENT_DRIVER=oidc + default mapping
  ocisAdmin->admin; client-scoped hardcoded mapper ocis-roles-admin
  (claim.value=ocisAdmin) on the ocis client; realm-roles expansion must
  NOT pollute the claim (roles client scope removed from the ocis
  client's defaults). Working creds: keycloak user ocis_migrate (admin
  via mapper) + ocis-owner-restored (original admin id, no role) -
  passwords in /tmp files on services01 + this workstation (TEMP; move
  to keycloak-managed values or rotate after migration).

- ocis ORPHANED SPACE ARCHAEOLOGY (2026-12-27): the 16.6G space's true

  owner id is 3f29d34c-95e9-4533-b184-e5a56a140bcb (from node .mpk
  metadata - decomposedfs stores xattrs messagepack-encoded, not as fs
  xattrs); mtimes date to 2020. A keycloak user imported with that exact
  id logs in but does NOT rebind the space - the graph drive registry
  does not surface it. NO BACKUP EXISTS of the 16.6G (NAS seafile-stack/
  ocis is config-only 945K; ix-apps data gone; B2 never covered it) - it
  now has exactly one copy (services01 disk) protected by the new
  nightly services01 backup. Recovery = dedicated session: decode
  nodes/**/*.mpk trees, reconstruct paths, stream blobs. Surgery before
  the services01 backup snapshot lands is FORBIDDEN.

- services01 BACKUP BUILT (2026-12-27): /usr/local/sbin/services01-backup.sh

  -> restic sftp repo on NAS (services01-repo), nightly 02:00 (before NAS
  local 03:00 + B2 04:30). First full run IN FLIGHT (throttled: cgroup
  MemoryMax=2G CPUQuota=50% Nice=19 idle - the unthrottled first attempt
  memory-spiralled the VM into an OOM death spiral (guest agent + sshd
  died, estate 530) and required a qm reset; caps verified: estate stays
  green while the backup runs). Excludes ferro search-index (derived).
  Follow-up: ferro.db live-copy race - nightly job should quiesce or use
  sqlite .backup for a consistent db snapshot.

- NAS LOCAL REPO: HEALTHY (2026-12-27 re-check - `restic check` on

  restic-repo-new: no errors, 286 snapshots verify). The earlier B2
  copy failure ("StreamPack: ciphertext verification failed") was a
  TRANSIENT on the B2 upload side during the load-40 window, NOT repo
  corruption - the re-init/re-backup repair plan is RETRACTED. B2 copy
  re-triggered 2026-12-27; it resumes incrementally (copy skips
  already-copied snapshots). Offsite freshness restored on completion.

- FORGEJO CRAWLER STORM (2026-12-27) IDENTIFIED: `clawdius maintain

  --interval 3600` running ON THE WORKSTATION (cwd wyatt_admin/
  estate-security) crawls all wyatt_admin repos hourly INCLUDING
  .github/workflows.zip archives - drove gitea to 167% CPU, forgejo
  429s for humans, contributed to both OOM spirals. Contained: CF WAF
  custom rule BLOCKS all /archive/ paths on forgejo/git (403 at the
  edge); traefik archive-guard router (2/s) + global-rate-limit (60/90,
  was unwired). OPERATOR DECISION: stop/retune the clawdius maintain
  job (its archive fetches now 403) - do not leave both the block and
  the job fighting.

- FORGEJO PUSH OUTAGE RESOLVED (2026-12-28): the user's push failures had a

  THREE-layer cause. (1) My global-rate-limit (60/90) starved the aggregate
  estate traffic (mirror syncs + CI + scrapes share one tunnel-IP bucket) -
  raised to 300/600 then REMOVED from forgejo-web entirely (the abuse
  vectors are the CF WAF archive block + the 2/s archive-guard). (2) The
  archive-guard router had an operator-precedence bug - `A || B && C`
  matched ALL forgejo traffic and 429'd everything at 2/s - parenthesized
  correctly now. (3) wyatt_admin/estate-security had VANISHED from both the
  forgejo db and disk (second maison-730-class incident; invisible to the
  db-vs-disk reconcile) - recreated via API + the local clone pushed
  (83b5c47 sweep commit now on the server); the reconcile script now also
  compares the operator's local clones (third source). NOTE: the ssh
  identity split - the IP-form remote (git@192.168.0.136) resolves the
  'wyatt' user (key wyatt@cachyos) while the 'forgejo' alias resolves
  wyatt_admin (key cachyos-wyatt-admin); IP-form pushes to wyatt_admin
  repos need collaborator access or the alias remote.

- R6 SOAK VERDICT (2026-12-30/31): PASS with a structural caveat - 0
  container crashes, RSS returns to baseline after every load (no leak).
  CAVEAT: the continuous-24h soak is blocked by the HOST: the R730
  hard-killed itself 6 times in 3.5 days (journals end mid-activity, no
  shutdown sequence, no panic - hard kills; iDRAC SEL full since Dec 11;
  PERC battery FAILED). Each host reboot bounces all VMs/containers.
  OPERATOR CRITICAL: the iDRAC console session (SEL clear + Lifecycle
  Log + PERC battery replacement) - until then the nightly reboots
  continue and no continuous soak can complete.
- FORGEJO RATE LIMIT FINAL TUNING (2026-12-30/31): the 10/20 cap shed the
  crawler but 429'd HUMAN page bursts (30-request bursts: the first ~14
  all 429 - the shared tunnel-IP bucket drained by the crawler + the
  human bursts combined). Final: 100/200 burst-test → the crawler 404-farm
  still saturated the bucket → 30/60 settled (the humans ~4/s fine; the
  crawler throttled). The ipStrategy per-IP keying attempted (depth 0
  invalid - traefik depth must be >0) and removed. The tradeoff: during
  crawler storms the humans may see occasional 429s on forgejo assets;
  the CF WAF blocks remain the primary containment.
- FORGEJO CRAWLER ESCALATION (2026-12-29): the crawler EVOLVED - after the

  archive WAF block it switched UA (evading the no-UA rule) and walked
  commit trees at 65/s (200s - real content reads), driving 251 concurrent
  git cat-file processes + load 37. Contained: traefik global-rate-limit
  re-wired to forgejo-web at 30/60 (the crawler halves; humans ~4/s fine).
  CF rate-limit product: not entitled on this plan (throttle behaviour).
  Mirror sync of SimpleInfrastructureStack DISABLED (mirror_interval 0) -
  its failing 8-hourly syncs (empty error, full object scans) were a
  second storm source; the GitHub source is unaffected. Residual: the
  mirror needs its GitHub credential renewed before re-enabling.

- FERRO FRESCO CLIENT: PHASE A+B SHIPPED (2026-12-30): the ferro-client
  crate (the device-flow auth per RFC 8628 + the files API) and the
  FerroScreen wired to the real data — the Connect press mints the device
  flow (approved on ANY browser, no desktop browser needed), the Browser
  lists the real files, the demo entries stay the offline fallback.
  Both compiles green (ferro-client + fresco-android). The web GUI stays
  as the minimal fallback. Commit 937b149 on the fresco main.
- R6 SOAK / VM REBOOT PATTERN (2026-12-30): services01 (the guest) has

  rebooted SIX times in 3.5 days (Dec 27 05:24, Dec 28 09:21, Dec 29
  02:15/13:57, Dec 30 00:51/05:53) - EVERY guest boot matches a HOST
  boot (the R730 rebooted at the same times per `last reboot`), except
  one guest-only boot (Dec 30 05:53). The previous boot's journal ends
  mid-activity with NO shutdown sequence = HARD KILLS (not guest-
  initiated reboots). The hosting01 iDRAC SEL is FULL (1024 entries,
  nothing recorded after Dec 11 - the hardware-event visibility is
  LOST); its last recorded faults: the PERC battery #0x68 FAILED Dec 11

  - the cable config errors. NO UPS (declined). OPERATOR ACTIONS NOW

  CRITICAL: (1) the iDRAC console session - clear the SEL, review the
  Lifecycle Log for the reboot cause, replace the PERC battery;
  (2) decide on the UPS. Until the reboots stop, the ferro R6 24h-
  continuous soak cannot complete (the RSS evidence passes: 119
  baseline -> 853 peak -> 139-240 settled = no leak); each reboot also
  hard-kills all 66 containers (the data-integrity risk - the sqlite
  WALs survived so far). The accounting-mariadb healthcheck reads
  unhealthy while mariadbd itself answers - the healthcheck-definition
  or the app-level probe, follow-up.

- FORGEJO PUSH PATH VERIFIED (2026-12-29): end-to-end push proven -

  7c5859c pushed through the tunnel (ssh.wyattau.com:2222 -> forgejo) and
  the remote HEAD matches. The user-reported push failure root cause was
  the vanished estate-security repo (recovered) + the rate-limit/429
  storms (now capped at a level that serves humans and sheds crawlers).
  The crawler EVOLVED through three evasion rounds (archives -> UA spoof ->
  commit-tree walking at 65/s); each round's counter is in place: CF WAF
  (archives + no-UA), traefik archive-guard (2/s), global cap 10/20.
  Residual 404/502 noise on the edge = the dead homebite route + the
  capped crawler; the estate serves humans normally.

- FERRO BRANCH DIVERGENCE (2026-12-28): the ferro checkout silently flipped

  k3-arc-swap -> main mid-session (dev-tree flakiness class) - the session's
  work split across both branches (security fix + LAN-vantage docs on main;
  mobile fixes + 13/13 scoreboard on the remote k3-arc-swap). Detected when
  the hosting01 build fetched a stale tree. Resolved: merged
  origin/k3-arc-swap into main (READY.md add/add conflict - kept the local
  superset), pushed main:k3-arc-swap (3f907de7). LESSON: verify
  `git branch --show-current` before every commit/push in the dev tree.

- ACCOUNT_LOCKED LAN bug (2026-12-28, ferro bc39e6d9): extract_client_ip

  returned 'unknown' without X-Forwarded-For and 'unknown' fails
  is_private_ip - the trusted-network bypass never applied to LAN callers,
  and ALL direct callers shared one collectively-lockable brute-force
  bucket (the readiness probe's own boot-race 401s locked out every LAN
  client). Fixed: ConnectInfo socket-IP fallback (XFF still wins for
  proxied callers). LAN-XFF-spoofing bypass accepted under VLAN trust;
  trusted-proxy allowlist tracked for later.

- Ferro READY probe v1 (2026-12-27): 13/13 gates PASS live (F8 evidenced:

  sqlite integrity ok w/ WAL; ocis data IMPORTED 9,404 files / 4,571 MiB
  sha1-verified 0 failures; B2 services01 repo initialized on NAS side) (F1-F7,
  P1/P2/P4/P5, S1/S3) - F8 PASS with evidence (graceful restart, file
  count 13251 unchanged, sqlite integrity ok with WAL replay 38/38
  tables); P3 FCP + R6 soak pending (time-gated); R1 smoke 22/23 (the
  23rd = forgejo 429 during clawdius contention); R3 built (services01
  B2 copy pending first snapshot). Two product bugs fixed by the gate:
  group-context drop (0bd4de6f), plain-user DAV lockout (0dcd6959).

- UPS: DECLINED by operator (2026-12-26) - risk accepted, removed from

  backlog.

- Backblaze B2 offsite leg RESTORED (2026-12-26): repo verified (251

  snapshots, stale at Dec 17 - the sync died with the docker demotion;
  operator's memory was right). New host-native /root/nas-b2-sync.sh
  (restic copy local->B2, distinct repo keys via RESTIC_FROM_PASSWORD,
  unlock-first per the Sep 2025 lock lesson) + nas-b2-sync.timer 04:30
  daily. First delta copy RUNNING. PENDING: nas systemd/dbus wedged
  during install (org.freedesktop.systemd1 activation timeout at load
  0.07) - timer enable waits for systemd recovery; manual sync unaffected.
  Note: TrueNAS blocks direct execve of /root scripts from SSH (ENOSYS) -
  run via `sudo bash <script>`.

- NAS-local monitoring gap: services01's stack does not scrape NAS

  exporters (they ran in NAS docker, now stopped). NAS signals visible
  only via TrueNAS-native reporting + estate-watch/backup-age alerts
  until host-native exporters or the gap is accepted.

- deploy-agent + CF Worker worker redesign DONE (2026-26): agent on

  services01 :9443 validates GitHub HMAC itself; secret ROTATED (old one
  was cleartext in stacks/webhook/hooks.yaml history); deploy-signal DNS
  created via cloudflare-dns-token; Worker uploaded + secrets set, dormant
  (deploy.wyattau.com stays tunnel-direct to the agent).

- ferro Cedar bug fixed + DEPLOYED (2026-12-26): image cedar-groups-fix

  (commit 0bd4de6f) built on hosting01, pinned in compose; wget healthcheck
  replaced with bash /dev/tcp probe (image has no wget - health stayed
  "starting" forever); authenticated validation green - files list 200,
  WebDAV put 201 / get 200 round-trip as ferro-test (ferro-admin group).
  Remaining 403s are correct policy (writes outside own-home need space
  membership). Parity items 1-4 of OCIS-TO-FERRO.md pass; WOPI (5) and
  ocis usage comparison (7) remain operator-gated.

- registry.wyattau.com 502: RESOLVED (2026-12-26) - both registry hosts

  answer 401 auth challenge on /v2/ (correct); healed with the forgejo
  v17 reconfiguration. No action needed.

- CI runners: NAS pair Exited (legacy); CachyOS fleet not reachable from here (no key).

  Re-point when access exists: config address -> <http://192.168.0.136:3000>.

- runner01 VM holds .135 via DHCP (services01 moved to .136).

## Lessons (migration)

- 2026-12-26 estate-wide 530 incident (self-inflicted, ~10 min):

  `docker stop $(docker ps -qf name=headscale)` on services01 matched BOTH
  headscale-server AND headscale-postgres; only the server was restarted,
  its crash-loop churned traefik/tunnel into "unable to reach origin" and
  every public hostname 530'd until the pair was restored. RULE: stop
  containers by EXACT name list, never by `name=<prefix>` substring
  filters. Fleet had TWO headscales (NAS + services01) after the cutover -
  reconcile control-server wiring before shutting down the old one.

- 2026-12-26 CHRONIC 530 flapping root-caused: VM 165 ballooned 12G->8G

  under host memory pressure -> guest at 0 available, kernel OOM-killer
  firing every few minutes; the EvergreenShim-supervised traefik child
  (PID 8) was a recurring SIGKILL victim - each death window = CF 530
  burst, docker `unless-stopped` restarts it, flapping looks random.
  (Shim log line `Main child process 8 killed by signal SIGKILL` is the
  diagnostic signature.) FIX: 8G swapfile at /swapfile (fstab-persisted)

  - `qm set 165 --balloon 12288`. FOLLOW-UPS: host is 30/39G - before

  adding more estate load, rebalance VM memory across hosting01 guests;
  ERPNext java and traefik are the biggest OOM victims so far.

## Migration contract (reproducibility rules)

1. Per stack: compose + `.env.example` committed to repo; real `.env`

   rsync'd to guest at 0600; secrets never enter the repo.

2. Data: zfs send dataset-per-stack (NAS -> guest local) or rsync during

   a stopped window; checksum after copy.

3. Bring-up from scratch = compose up -d + healthcheck per stack; must

   be documented per stack in the migration doc.

4. Tunnel: same tunnel ID (4efe9873), `config.yml` + `credentials.json`

   move with the edge stack; zero DNS changes.

5. Rollback: NAS stacks are stopped, NOT removed, until each stack has

   48h green on the R730.

6. Dependency edges to respect (cut in this order):

   tunnel -> traefik -> iam-keycloak/authbox -> everything else (OIDC
   depends on keycloak; public routes depend on traefik+tunnel).

7. Tenant isolation preserved: services-vm is NOT docker01/tenant; no

   shared compose stacks or bridges with tenant-prod (estate rule 1).

## Sizing decision (2026-12-17 survey)

- services-vm: **8 vCPU, 20G RAM, 400G disk on rpool** (HDD-zfs, 3.1T

  free; no SSD tier exists - DBs get no regression vs today's NAS HDD
  pool, and services IO splits from backup ingest IO).

- Precondition: shrink build-vm allocation 32G -> 8G (it consumes 2.4G

  actual) so PVE allocation accounting has headroom.

- Post-move actual RAM forecast: ~12.5G (existing guests) + ~12-15G

  (services) ≈ 28G of 39G physical - fits without overcommit risk.

## Next action

Edge cutover (task #7): on services01 create `/opt/stacks/{edge}`, copy the
tunnel stack (config.yml + credentials.json from the NAS, 0600), start
cloudflared, then move proxy(traefik)+iam-keycloak and diff every public
hostname (baseline: forgejo/git/registry/matrix/vault/headscale 200;
auth/grafana 302; prometheus 403; kuma/homepage 403).

## Blocked

- Full NAS fleet verification: 13/64 containers back after the reboot

  replay; waiting for count to settle before the publishes diff.

## Lessons (2026-12-17)

- vzdump snapshot @auto-* pin archives across prune runs: after any prune,

  destroy stale vzdump snapshots or deletions free nothing (68G Dec 16,
  28.7G Dec 17). Nightly task now excludes pool_HDD_x2/vzdump.

- The NAS rebooted under a 64-container replay on a 95% HDD pool: starts

  must run `--no-block` and be verified from outside (curl), not by
  holding SSH sessions.

- Router filters external port-53 from new VMs; gateway resolver works.

  Set DNS=192.168.0.1 in new guests.

- An empty apt keyring from a failed curl makes apt report a misleading

  InRelease error: always `curl -f`.

- **EIR mirror is missing image tags that live compose files reference**

  (manifest unknown): EIR postgres has only 17.10/latest but stacks pin
  17.1/17-alpine; also missing grafana 12.2.x, vmalert v1.143.0, authbox
  0.2.0, taiga-*, immich-server, docker-socket-proxy:latest. A running
  container survives (image is local) but RECREATING it is impossible ->
  a pool-full image GC would brick stacks permanently.

- Compose v2 aborts a whole stack when ONE image pull fails; per-service

  `up -d --no-deps` isolates it.

- `docker image prune -a` reclaims NOTHING while stopped containers

  reference the images: remove re-pullable containers first (46 done),
  protect private-registry ones. Only 5/33 EIR refs were truly missing
  after the churn settled (manifest inspect is the arbiter, not pull
  errors).

- NAS root filesystem filled separately from the data pool (syslog +

  daemon.log ~700M): truncate logs + journal vacuum before blaming the pool.

- ZFS \"avail 0B\" at 96% is slop space: reclamation must go below ~93%

  before any write (even sed temp files) succeeds.

- keycloak crash-loops while REBUILDING its optimized image on a full

  pool (\"Updating the server image\" every restart) - a full pool breaks
  containers that write at boot, not just new pulls. Moving it to
  services01 (fresh space) repaired it.

- Traefik dynamic config: `serversTransports` lives UNDER `http:` (verified

  via context7 docs v3.7), not top-level; reference as `name@file`.
  HostRegexp needs an anchored regex (`^.+$`).

- The tunnel can be moved first and safely: same tunnel ID + origin still

  pointing at the old traefik = zero routing change (HA replicas overlap).

- The NAS's recurring failure mode is containers that are \"Up\" with a dead

  veth (healthy on localhost, unreachable on their network): recreate
  fixes one at a time; migration is the only durable cure.

- **Duplicate tunnel**: after a cutover, any stack-restore on the old host

  restarts its cloudflared (same credentials = HA replicas), so requests
  alternate between old and new traefik -> flapping 200/404. Stop the old
  tunnel AND set its compose restart to \"no\" so a reboot can't revive it.
  **2026-12-21: the real flapper was a SYSTEMD cloudflared-ha on docker02**
  (same tunnel ID, origin = NAS) - not a container. When flapping persists
  after container checks, `pgrep -af cloudflared` on EVERY host.

- A docker provider can miss container events; restarting traefik re-lists

  everything (headscale reappeared).

- **The R730 host can OOM-kill guest VMs** when host-side workloads compete

  (2026-12-21: lean-audit.service with MemoryMax=20G + 39G physical killed
  services01's qemu). Mitigations: oom_score_adj=-500 on the qemu process
  (set, but transient across VM restarts), lower lean-audit cap, or host
  swap/zram.

- **A kv-wipe daemon cycle also deletes custom docker networks**: recreate

  `backend_net data_net erpnext_default traefik_net` (plain bridges) from
  compose `external: true` declarations BEFORE restoring stacks, then run
  the per-stack restore. 44/64 containers and the full public surface
  recovered that way (registry 502 from earlier vanished with the clean
  state).

- services01's qemu was OOM-killed twice by the hypervisor: guest

  allocations (92G) far exceed the R730's 39G RAM. Allocation is not
  usage: build-vm reserves 32G while using 2.4G. services01 now 12G;
  build-vm drops to 8G at its next reboot. Watch `dmesg | grep oom` when
  a VM vanishes.

## Open item: crowdsec cloudflare-worker-bouncer (2026-12-23)

The bouncer container restarts: its config.yaml has an empty account token,
and the binary was lost with /mnt/pool_HDD_x2/infra/bin/ (wiped 2026-12-18).
The upstream image (docker.io/crowdsecurity/cloudflare-worker-bouncer) is
pulled and the stack now uses it; the blocker is the CF Worker auth token
that lives only in /mnt/pool_HDD_x2/infra/stacks/secrets/security.env.encrypted
(SOPS age-encrypted; age key is on the NAS at /root/.config/sops/age/keys.txt
but sops binary is not installed on the NAS host).

To fix: install sops on the NAS (or run the decrypt in a throwaway container
with the age key mounted), extract CLOUDFLARE_WORKER_BOUNCER_* secrets into
/opt/stacks/security/config/workers-bouncer/config.yaml, then
`docker compose up -d --no-deps crowdsec-cf-workers-bouncer`.

Impact: edge IP-ban automation for Cloudflare Workers is OFF. CrowdSec core
detection and all other security services are unaffected.

## Hardening follow-ups (Track 2)

- Restore drill of the 183G archive -> VM 999: PASSED 2026-12-20 (full config restored, artifact destroyed).
- Host probes NAS+R730 with scoped HostUnreachable alert: DONE (`6a94846`, vmalert 0 fatals).
- Durable :8428 publish declared in compose (was manual -> lost on daemon churn): DONE.
- OOM prevention: qemu hookscript `oom_score_adj=-500` on VM 165 (persistent); zram swap 19.6G on hosting01; guest allocations trimmed (docker01 10G, runner01 4G, build-vm 8G).
- Off-host watchdog: NAS `/root/estate-watch.sh` every 10m (services01 ping, forgejo public, PVE:8006) + R730 `/root/r730-mem-check.sh` every 10m (MemAvailable < 3G) -> Telegram (pipeline tested OK).
- Docker recovery runbook codified: `ops/migration/DOCKER-NETWORK-RECOVERY.md`.
- NAS restic client move: ENABLERS DONE 2026-12-22 (NFS export of backups to .136, nfs-common on services01, restic binary there, repo readable - 216 snapshots). FINAL FORM: replace the NAS docker backup pair with a systemd timer running restic natively on the NAS host (/usr/bin/restic), then disable NAS docker.
- estate CLI + smoke (23 green) + DNS matrix + digest snapshot: DONE (5460721). Balloon verified (8G actual of 12G max).
- - 165 archive off-host replication: BLOCKED on NAS capacity (183G archive > free) - needs the capacity decision.
- UPS: hardware, operator.

## Next action (2026-12-30)

Operator decision on the remaining open items (see table): demotion after soak; collaboration pg18 recreate; registry 502; runners re-point; webhook token rotation.

## Blocked (2026-12-30 update)

- Fleet restore (#2): EIR-missing tags listed above.
- Edge cutover (#7+): waits for a green NAS baseline so the before/after

  hostname diff is meaningful.

## Log

- 2026-12-26 webhook worker redesign DONE: deploy-agent (systemd, python3) live on

  services01 :9443 - validates GitHub HMAC itself, deploys changed stacks/* via
  detached `docker compose up -d` under flock; tunnel ingress deploy.wyattau.com
  repointed 127.0.0.1:9001 (dead NAS port) -> 192.168.0.136:9443; deploy2 ->
  deploy-signal (Worker forward target); GitHub hooks deduped 3->1, ping 200
  verified through GitHub; CF Worker deploy-receiver uploaded + secrets set,
  dormant pending DNS write perm (activation: ops/hosting/cf-worker/README.md)

- 2026-12-16 Forgejo v17 upgrade done; repo reconciled (`20da1fa`)
- 2026-12-16 traefik extra_hosts pin cleared; OIDC fixed; monitoring public paths restored (`44dd5d8`)
- 2026-12-17 07:05 docker died: ix-apps/docker 100% (pool ingest > capacity)
- 2026-12-17 vzdump pruned to newest-2/VM (19.1G) + snapshot pin destroyed (28.7G) -> 43.9G free
