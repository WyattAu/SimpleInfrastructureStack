# VM deployment on hosting01 (R730) - information pack

Everything needed to deploy any test (or real) VM on the R730, with full
paths. Two routes: **Path A** for a fast throwaway test VM (~5 min), **Path
B** for terraform-managed VMs that survive rebuilds and show up in state.

---

## 1. Host facts

| Fact | Value |
|---|---|
| Node | `hosting01` - Dell R730, 2× E5-2620 v4 (16c/32t), 39 GiB RAM |
| Proxmox | `pve-manager/9.2.2`, kernel `7.0.2-6-pve` |
| Mgmt IP | `192.168.0.120` (zone A, `.0.x`) |
| VM datastore | `local-zfs` (`rpool` - 3.2 TB, ~1% used, ONLINE) |
| Snippets dir (cloud-init) | `/var/lib/vz/snippets/` on hosting01 |
| Templates | VM 9000 = Ubuntu 24.04 · 9001 = 22.04 jammy · 9002 = 18.04 bionic · 9003 = 16.04 xenial |
| VMs in place | 110 docker01 (tenant) · 120 docker02 (staging+canary) · 130 tradebot · 150 gpu-lab |
| Load rule | leave headroom: host has ~39 GiB; docker01 alone reserves 20 GiB |

---

## 2. Access - full paths

```bash
# SSH to the PVE host (root)
ssh -i ~/.config/opencode/keys/hosting01-deploy-ed25519 root@192.168.0.120

# SSH to any guest (the same key is authorized for wyatt@ on all guests)
ssh -i ~/.config/opencode/keys/hosting01-deploy-ed25519 wyatt@<guest-ip>

# PVE API token (terraform/deploy.sh uses this)
#   file:   ~/.config/opencode/keys/pve-hosting01-terraform
#   format: terraform@pve!terraform=<secret>   (the full identity string)

# The estate deploy key (authorized on hosting01 root + all guests)
#   file:   ~/.config/opencode/keys/hosting01-deploy-ed25519
#   pubkey: ~/.config/opencode/keys/hosting01-deploy-ed25519.pub
```

Repo-side paths (SimpleInfrastructureStack):

```text
~/dev/src/github.com/WyattAu/SimpleInfrastructureStack/
├── ops/hosting/deploy.sh              # full deploy pipeline (build->snippets->terraform->guests)
├── ops/hosting/deploy-cloudinit.sh    # lint + upload snippets to hosting01
├── ops/hosting/tradebot-user-data.yaml # cloud-init example (docker+ufw+keys)
├── ops/hosting/gpu-lab-keys.pub       # cloud-init ssh keys file (on hosting01)
├── ops/hosting/TRADEBOT.md            # the tradebot VM pack (same patterns)
├── ops/hosting/GPULAB.md              # the GRID K2 verdict + gpu-lab state
├── terraform/hosting/                 # terraform: docker01.tf, tradebot.tf, variables.tf...
│   ├── terraform.tfstate              # local state (docker01/02/tradebot tracked)
│   └── providers.tf                   # PVE endpoint/token wiring
└── AUDIT-2026-11-27.md                # the current estate audit
```

---

## 3. Path A - fast test VM (~5 minutes)

All commands run on hosting01 (via the root SSH above) unless noted.
This is how tradebot (130) and gpu-lab (150) were built.

### 3a. Clone a template

```bash
# pick the template: 9000 (24.04) · 9001 (22.04) · 9002 (18.04) · 9003 (16.04)
qm clone 9001 140 --full 1 --name test-vm        # full clone to VMID 140
qm set 140 --cores 2 --memory 4096               # size it
qm resize 140 scsi0 32G                          # grow the root disk
```

### 3b. Network + cloud-init

```bash
qm set 140 --net0 virtio,bridge=vmbr0,firewall=0     # DHCP on the .0.x segment
qm set 140 --ciuser wyatt \
  --sshkeys /var/lib/vz/snippets/gpu-lab-keys.pub    # the key file already on hosting01
qm set 140 --ipconfig0 ip=dhcp
qm start 140
```

The guest comes up with: your SSH key authorized for `wyatt@`, DHCP on
`.0.x`, qemu-guest-agent running. Find its IP from the workstation:

```bash
ssh root@192.168.0.120 "qm guest cmd 140 network-get-interfaces" | grep 192.168
```

### 3c. What the templates already contain

- qemu-guest-agent · cloud-guest-utils · python3 (per-release version)
- DHCP networking on eth0/ens18 · growpart-enabled root

Add per-VM tooling after first boot (docker, ufw, etc.) - see
`ops/hosting/tradebot-user-data.yaml` for the pattern if you want it
baked in via cloud-init instead (the `packages:` + `runcmd:` sections).

### 3d. Gotchas that cost us time (learned the hard way)

| Gotcha | Detail |
|---|---|
| `qm create` arg errors on PVE 9.2 | Some flags (`--tags`, multi-part `--startup`) reject in one call - use stepwise `qm set` after create, verify with `qm config <vmid>` |
| OVMF boot menu hang | Fresh efidisk0 = no BootOrder -> the VM sits at the UEFI menu forever. Either use SeaBIOS (default, boots fine) or send Enter via the QEMU monitor: `echo 'sendkey ret' \| qm monitor <vmid>` |
| jammy+ cloud images are UEFI-only | SeaBIOS says "not a bootable disk" - use OVMF for 22.04/24.04 images, SeaBIOS is fine for 18.04/16.04 |
| `--efidisk0 local-zfs:1,efitype=4m` | Required when using OVMF; creates the 1M vars disk |
| iothread warning | `iothread=1` needs `virtio-scsi-single` controller - the warning is cosmetic |
| Port 3000/8080/8428 on the NAS | The TrueNAS docker daemon's restart loses manually-added port publishes - if a NAS service is unreachable after a NAS reboot, restart the docker daemon once |
| Don't clone 9002/9003 for anything security-sensitive | bionic/xenial are EOL (no security updates) - fine for isolated test VMs, not for anything exposed |

---

## 4. Path B - terraform-managed VMs

The managed path: the VM lands in `terraform.tfstate`, survives audits,
and gets destroyed/rebuilt cleanly. docker01/02 and tradebot (130) are
tracked here.

### 4a. Write the resource

New file: `terraform/hosting/<name>.tf` - copy the pattern from
`tradebot.tf` (the simplest complete example: clone, cpu, memory, disk,
net0, cloud-init snippet reference, startup order).

Key knobs:

```hcl
resource "proxmox_virtual_environment_vm" "<name>" {
  name      = "<name>"
  node_name = var.pve_node          # "hosting01"
  vm_id     = <unique-vmid>         # 140+ free; avoid 100-129 (taken/planned)
  clone { vm_id = var.template_vm_id }   # 9000 = Ubuntu 24.04
  ...
}
```

Free VMIDs: **140+** (100-139 are used or reserved; 9000-9003 are templates).

### 4b. Apply

```bash
cd ~/dev/src/github.com/WyattAu/SimpleInfrastructureStack/terraform/hosting
eval "$(ssh-agent -s)"; ssh-add ~/.config/opencode/keys/hosting01-deploy-ed25519
export TF_VAR_pve_endpoint="<https://192.168.0.120:8006/">
export TF_VAR_pve_api_token="$(cat ~/.config/opencode/keys/pve-hosting01-terraform)"
export TF_VAR_datastore_id="local-zfs"
export TF_VAR_docker01_memory_mib=20480
DEPLOY_PUB="$(tr -d '\n' < ~/.config/opencode/keys/hosting01-deploy-ed25519.pub | sed 's/^/"/;s/$/"/')"
export TF_VAR_ssh_admin_keys="[$DEPLOY_PUB]"
terraform plan -input=false        # verify: "1 to add, 0 to change, 0 to destroy"
terraform apply -input=false -auto-approve
```

`ops/hosting/deploy.sh` wraps all of this (steps 2-3) plus the ansible
guest bootstrap - read it before bypassing it.

### 4c. Cloud-init snippets

Compose-file stacks are declared in
`/mnt/pool_HDD_x2/infra/stacks/stacks/<stack>/docker-compose.yml` on
hosting01 (not in terraform). User-data snippets go to
`/var/lib/vz/snippets/<name>-user-data.yaml`, linted+uploaded by:

```bash
bash ops/hosting/deploy-cloudinit.sh 192.168.0.120
```

NOTE: the terraform vm resource references the snippet by
`user_data_file_id = "local:snippets/<name>-user-data.yaml"` - the file
must exist on hosting01 BEFORE `terraform apply`.

---

## 5. Network map

| Segment | Where | Notes |
|---|---|---|
| `.0.x` (192.168.0.0/24) | vmbr0, DHCP from the router | all current guests live here |
| `.1.x` (192.168.1.0/24) | the workstation (192.168.1.1) is the router | enp3s0 on the workstation; the NAS is 192.168.0.110 |
| Tenant bridge | vmbr1-style (10.10.10.x) | docker01's tenant net - do not touch without review |
| Cross-zone | the workstation forwards .0.x↔.1.x | firewalld intra-zone forward enabled 2026-11-27 |

Cross-zone routing is firewalld-filtered on the workstation: a new VM on
`.0.x` can reach `.1.x` services (authbox :9005 etc.) via the intra-zone
forward that was enabled 2026-11-27. If a new VM needs the reverse
direction, add the interface pair to the same zone first.

---

## 6. Storage notes

- `local-zfs` = rpool on the R730 (3.2 TB, ONLINE, 1% used) - fast, local,

  snapshot-capable. `qm resize <vmid> scsi0 <size>` grows the zvol; the
  guest's growpart expands the fs at next boot.

- The zfs-snap.timer on hosting01 snapshots hourly (48 hourly + 14 daily

  retained) - VM disks are covered automatically.

- TrueNAS (`pool_HDD_x2` 3.2 TB mirror, DEGRADED->cleared) is a separate

  box - its docker data-root is `/mnt/.ix-apps/docker` and its daemon
  restart needs one clean restart to rebind publishes (see AUDIT §F1).

---

## 7. Known-good images on hosting01 (docker)

```text
rust:bookworm · rust:1-bookworm · rust:1.95-bookworm · rust:1.97-bookworm
sis-ci-rust:1                       # the sis-rust CI label image
postgres:15-alpine · postgres:16-alpine
ci-warm-rust · ci-warm-node         # the warm CI containers
```

These are what the forgejo runners use for `docker://` labels - a new
runner label can point at any of them, or at a public image (the runner
pulls it).

---

## 8. Test log - 2026-11-28 (Path A re-validation, FAILED)

Path A was re-validated end-to-end on 2026-11-28. **It is currently broken.**
Three configurations were tested against template 9001 (jammy); none booted:

| Attempt | Config | Result |
|---|---|---|
| 1 | Path A verbatim (SeaBIOS inherited, DHCP) | no DHCP lease, no agent, idle CPU |
| 2 | Gotcha-table remedy (OVMF + efidisk0 efitype=4m + `boot: order=scsi0`) | same |
| 3 | Pure clone of 9001, zero modifications | same |

Evidence: guest MAC visible on vmbr0 with link-local v6 only (no v4 lease);
`qm guest cmd` unreachable; `pressurecpufull: 0` throughout (firmware/panic
state, not a slow boot); template base disk structure verified healthy on the
host (GPT: BIOS-boot p14 + ESP p15 + root p1 - the image is not obviously
truncated or mis-imported). Tradebot (130), gpu-lab (150), and template 9000
are all **SeaBIOS** with no efidisk - so tradebot/gpu-lab were almost
certainly NOT built by Path A from template 9001 as claimed in §3, and the
§3d row "jammy+ cloud images are UEFI-only" does not match these templates
(9000/9001 carry no OVMF config at all).

Errata found:

1. §1 "Free VMIDs: 140+" is stale - VM 140 is now `calib-vm` (static

   192.168.0.180). Free from **141+** as of 2026-11-28.

2. §3 Path A does not produce a booting VM with template 9001. Template

   9001 needs a rebuild (re-import a fresh jammy cloud image and boot-test
   the template before re-templating) - or point Path A at 9000 (untested
   at audit time).

3. §3d's UEFI row and the OVMF remedy do not repair template 9001; do not

   burn time on firmware permutations before screenshotting the console
   (`echo 'screendump /tmp/x.ppm' | qm monitor <vmid>` did not work via the
   HMP pipe - use the noVNC console in the web UI).

Cleanup: test clones 141/142 destroyed. calib-vm (140) untouched - not ours.

---

## 8. Template 9004 - the working noble template (2026-12-01)

Templates 9000/9001 are **broken on this host**: the running qemu
(11.0.0) silently fails to attach PVE-generated cloudinit drives, so
clones boot with no users, no keys, no network. Template 9004 was built
by hand and is the one to clone:

- Ubuntu 24.04 cloudimg (Oct 2026 build), virtio-scsi root on local-zfs
- qemu-guest-agent installed, enabled
- grub: `net.ifnames=0 biosdevname=0` + serial console -> NIC is `eth0`,

  matching PVE's generated network-configs

- wyatt + the estate deploy key, sudo NOPASSWD, docker group
- clones: `qm clone 9004 <vmid> --full 1` - then resize the disk

  (`qm resize <vmid> scsi0 32G`) - the template inherits the cloudimg's
  3.5G disk. First netplan inside clones uses a glob match (`e*`),
  so any interface naming works.

Build recipe (reproducible): seed ISO (user-data + meta-data, NO
network-config - a network-config with an interface glob crashes
cloud-init's netplan renderer) attached as a plain SCSI disk, boot once,
`cloud-init clean` + shutdown via the seed's runcmd, detach the seed,
`qm template`. The seed user-data that finally worked is embedded in the
build history of `/tmp/seed9004/user-data` on hosting01 (validate the
YAML with python before generating the ISO - one bad line silently
disables the whole user-data).

Caveat: terraform `initialization` blocks still generate ide2 cloudinit
drives, which do not attach on qemu 11 - provision from template 9004
without an `initialization` block (see terraform/hosting/runner01.tf).
