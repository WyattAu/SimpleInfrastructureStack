# R730 (hosting01) hardware maintenance runbook

The R730's PCIe slots are **not hot-plug** - any card pull/insert is a full
power-down window. This runbook makes it mechanical. Prereq:
`~/.config/opencode/keys/idrac-hosting01.env` (0600) carries the iDRAC
credentials (see `ops/hosting/r730-power`).

## What lives on the box

| VM | Role | Downtime impact |
|---|---|---|
| docker01 (110) | **tenant prod** | production |
| docker02 (120) | staging | CI/staging |
| tradebot (130) | trading bot | bot offline |
| calib-vm (140) | calibration | offline |
| runner01 (145) | forgejo CI runner | CI paused |
| gpu-lab (150) | stopped (GPUs removed Dec 9) | none |

Nightly gates to avoid: vzdump 03:21 (PVE), tenant sweep 03:39-04:31
(docker01), backup.sh 03:00 (NAS). Windows should end before ~03:00 or
start after ~05:00.

## Procedure

1. **Preflight** (no downtime yet):
   - `r730-power status` -> must answer (credentials work)
   - `for id in 110 120 130 140 145; do grep -H onboot /etc/pve/qemu-server/$id.conf; done`
     - every VM that must return needs `onboot: 1`
   - Config edits for the change (e.g. remove hostpci lines) - do these

     BEFORE the shutdown; back up: `cp /etc/pve/qemu-server/<id>.conf{,.pre-<change>}`

2. **Graceful shutdown** - least critical first, tenant prod last:

```bash
   qm shutdown 140 --timeout 60   # calib-vm
   qm shutdown 130 --timeout 60   # tradebot
   qm shutdown 145 --timeout 60   # runner01
   qm shutdown 120 --timeout 60   # docker02 (may need a second attempt)
   qm shutdown 110 --timeout 60   # docker01 LAST
   qm list                        # wait until 0 running

```bash

   If a VM refuses ACPI twice: `qm stop <id>` (hard) - note it for the
   post-boot check (fsck risk).

3. **Power off + pull**:

   ```bash
   systemctl poweroff   # from hosting01
   r730-power status    # from workstation: confirm "Chassis Power is off"

   -> physical work (ESD care, retention latches, card order).
   The iDRAC stays reachable the whole time (standby power).

4. **Power on**:

```bash

   r730-power on
   # boot reaches SSH in ~3-5 min; then poll:
   ssh root@192.168.0.120 uptime

```bash
   If boot hangs at POST: a hardware-change F1 prompt may be waiting -
   iDRAC virtual console (`<https://192.168.0.50>`) to dismiss it.

5. **Verify**:

```bash

   qm list                     # 5 running
   systemctl is-active fan-temp-ctl.timer   # re-arms 2 min after boot
   ipmitool sdr type temperature | grep -E "Exhaust|0Eh|0Fh"
   ssh wyatt@192.168.0.127 uptime   # docker01
   ssh wyatt@192.168.0.129 uptime   # docker02

```bash

6. **Record**: AUDIT doc entry + commit.

## Gotchas learned 2026-12-09

- Third-party PCIe cards (anything iDRAC doesn't recognize) force

  ~11,000 RPM fan baselines. Dec 9 pulled two GRID K2s; a C-Media Xonar
  DGX audio card REMAINS (operator testing it) - the fan-temp-ctl
  controller masks its effect while it sits in a slot.

- The fan controller (`fan-temp-ctl.timer`) does not survive reboot;

  systemd re-arms it 2 min post-boot. Two loud minutes per boot is the
  designed worst case.

- Front-panel power works fine; remote power needs the iDRAC env file

  staged. Do not open windows without it.

## Incident lessons 2026-12-10/11 (BIOS flash -> PERC fault -> recovery)

**What happened**: the approved BIOS 2.7.1->2.10.5 flash reset the boot
configuration. Chasing it with repeated reboots and BIOS/UEFI mode
flips wedged the PERC H730 (`MFI Register State 0xF0FF0302`): all 8
disks vanished from every boot path (UEFI list, legacy list, Boot From
File, ePSA) for hours. A full AC power drain (both cords, 5+ min) plus
the controller's own recovery in its Configuration Utility cleared it;
the box then booted legacy-BIOS into PVE with all 5 VMs.

**Hard truths established**:

- **This box is a LEGACY-BIOS install.** Its ESP holds `i386-pc` grub

  only (no `grubx64.efi`). Boot mode must stay **BIOS**. Never flip it
  to UEFI "to fix boot" again.

- **iDRAC8 2.86 (final release) cannot validate current Dell firmware

  packages** ("Unable to verify Update Package signature"): 2026-signed
  DUPs vs 2024 certificate store. Out-of-band firmware updates through
  the iDRAC are permanently blocked. **Firmware updates run from PVE**
  using the Dell Linux DUP (verified working: PERC 25.5.9 forced
  reinstall, 2026-12-11).

- A PERC fault survives warm reboots, 5-min AC drains and iDRAC

  reinstalls *sometimes*; a real AC drain + controller config utility
  recovery is the proven path. Do not power-cycle repeatedly while a
  controller is initializing.

- The PERC cache battery was degraded ("ROMB Battery low" warnings from

  Nov 20) and was removed 2026-12-11 (write-through mode; controller
  health Warning is expected).

- The iDRAC's health rollup can read Critical with no API-visible cause

  (likely chassis-intrusion latch from opening the case). Check the
  iDRAC UI logs.

- **Before/after any firmware change**: run

  `ops/hosting/r730-config-capture.sh` and diff the snapshots. It
  records boot mode/order, NVRAM boot entries, storage layout and
  firmware versions under `ops/hosting/state/r730/`.

- iDRAC oddities on this firmware: VirtualMedia endpoint 400,

  BootOptions DELETE 405, account password PATCH 500, SSH hangs, VNC
  keyboard drops keys during POST. Do not build procedures that depend
  on them.

