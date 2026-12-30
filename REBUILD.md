# DR runbook - rebuilding hosting01 (R730) and the NAS from scratch

The honest answer to "can we boot the R730 and the NAS from scratch and
achieve the current state": **yes, in roughly 4–8 hours of work**, because
nearly everything that matters lives on the 3.2 TB data mirror
(`pool_HDD_x2`), whose disks survive any reinstall. This runbook is the
recovery order. Audit context: `AUDIT-2026-11-27.md`.

## What survives (on pool_HDD_x2 - the disks are the recovery)

- `infra/stacks/stacks/*/docker-compose.yml` - every service definition

  (the source of truth for the 20 stacks; `docker compose up -d` per dir
  brings the services back)

- `infra/secrets/b2.env` (0600) - B2 offsite credentials
- `infra/backups/truenas-config/truenas-config-*.db` - daily TrueNAS

  config DBs (users, apps registry, network config, datasets)

- `infra/backups/terraform-state/terraform-hosting-*.tfstate` - daily

  terraform state (VM definitions, disks, IDs)

- `tank/datasources/` - appdata volumes, git repos (forgejo /data),

  backups (ferro SQLite, postgres dumps, restic repos)

- Tenant backups on docker02: restic local + encrypted B2

## What does NOT survive

- The TrueNAS boot pool config DB lives at `/var/db/system/...` - a

  boot-pool reinstall loses the *live* config (the daily DB copies on
  pool_HDD_x2 are the recovery).

- The workstation's `~/.cache/cargo-target` (purged hourly by design).
- Forgejo runner registrations (re-register from the forgejo UI; the

  tokens live in the runner containers' appdata).

- VM 130/150 hostpci passthrough bindings (vfio/modprobe configs on

  hosting01's boot pool - re-run the vfio setup for the gpu-lab).

## Recovery order

### 1. NAS (TrueNAS SCALE)

1. Install TrueNAS SCALE onto the boot device (the ISO).
2. **Import pool_HDD_x2** - Storage → Import Pool; the disks are intact,

   the data is intact.

3. Restore the config: System → General → Upload Config → the latest

   `/mnt/pool_HDD_x2/infra/backups/truenas-config/truenas-config-*.db` →
   reboot. Users, datasets, network, apps registry all come back.

4. Services: `cd /mnt/pool_HDD_x2/infra/stacks/stacks/<stack> &&

   docker compose up -d` for each stack dir (monitoring, operations,
   dogfood, security, storage, vpn, tunnel, utility, photos, documents,
   books, rss, backup, vaultwarden, ferro, headscale…).

5. Forgejo runners: re-register from the forgejo UI (the runner tokens).

### 2. hosting01 (R730 / Proxmox)

1. Install Proxmox VE onto the boot disk.
2. `zpool import rpool` - the 3.2 TB pool with all VM disks (zvols)

   imports intact.

3. The network: vmbr0 (the .0.x mgmt bridge) + vmbr1 if used.
4. The VMs: two options:
   - **terraform**: copy the latest

     `/mnt/pool_HDD_x2/infra/backups/terraform-state/terraform-hosting-*.tfstate`
     back to `terraform/hosting/terraform.tfstate`, then
     `terraform plan` - the disks and VMs are in state; the PVE host
     endpoint re-attaches.

   - **manual**: `qm create` per the VM configs (the guide:

     `ops/hosting/VM-DEPLOYMENT-GUIDE.md`), attach the existing zvols
     (`qm set <vmid> --scsi0 local-zfs:vm-<id>-disk-0`), boot.

5. The templates: rebuild 9000–9003 from the Ubuntu cloud images (the

   qm-import flow in `ops/hosting/VM-DEPLOYMENT-GUIDE.md` §templates).

### 3. Workstation

Outside this audit's scope (the machine: the operator's daily driver;
the restore from its own backups).

## Verification checklist

- <https://forgejo.wyattau.com> - up, repos present
- The runners ×2: registered, a test job runs
- authbox: `curl <http://192.168.0.110:9005/.well-known/openid-configuration>`

  → 200

- VictoriaMetrics: `curl <http://192.168.0.110:8428/api/v1/query>

  --data-urlencode 'query=up{instance=~"192.168.0.12.*"}'` → the guests
  up

- docker01: the ferro canary's /healthz → 200
- The offsite marker:

  `cat /mnt/pool_HDD_x2/tank/datasources/sis/backups/.offsite-last-success`

  - fresh after the next backup cron
- The B2: `rclone lsf :b2:SisInfraBackup/ferro/` - the latest .db

## The gaps this runbook does not close

- pgrust (the Rust Postgres): v0.4-beta is explicitly not

  production-ready; the evaluation fork (WyattAu/pgrust) is the
  experiment track. Not a DR dependency.

- The workstation's tailscale re-enrollment (the operator's device).
- Anything on the retired CI box (192.168.1.191) - it's freed.
