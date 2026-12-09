# R730 (hosting01) hardware maintenance runbook

The R730's PCIe slots are **not hot-plug** — any card pull/insert is a full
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

Nightly gates to avoid: vzdump 03:21 (PVE), tenant sweep 03:39–04:31
(docker01), backup.sh 03:00 (NAS). Windows should end before ~03:00 or
start after ~05:00.

## Procedure

1. **Preflight** (no downtime yet):
   - `r730-power status` → must answer (credentials work)
   - `for id in 110 120 130 140 145; do grep -H onboot /etc/pve/qemu-server/$id.conf; done`
     — every VM that must return needs `onboot: 1`
   - Config edits for the change (e.g. remove hostpci lines) — do these
     BEFORE the shutdown; back up: `cp /etc/pve/qemu-server/<id>.conf{,.pre-<change>}`

2. **Graceful shutdown** — least critical first, tenant prod last:
   ```
   qm shutdown 140 --timeout 60   # calib-vm
   qm shutdown 130 --timeout 60   # tradebot
   qm shutdown 145 --timeout 60   # runner01
   qm shutdown 120 --timeout 60   # docker02 (may need a second attempt)
   qm shutdown 110 --timeout 60   # docker01 LAST
   qm list                        # wait until 0 running
   ```
   If a VM refuses ACPI twice: `qm stop <id>` (hard) — note it for the
   post-boot check (fsck risk).

3. **Power off + pull**:
   ```
   systemctl poweroff   # from hosting01
   r730-power status    # from workstation: confirm "Chassis Power is off"
   ```
   → physical work (ESD care, retention latches, card order).
   The iDRAC stays reachable the whole time (standby power).

4. **Power on**:
   ```
   r730-power on
   # boot reaches SSH in ~3-5 min; then poll:
   ssh root@192.168.0.120 uptime
   ```
   If boot hangs at POST: a hardware-change F1 prompt may be waiting —
   iDRAC virtual console (`https://192.168.0.50`) to dismiss it.

5. **Verify**:
   ```
   qm list                     # 5 running
   systemctl is-active fan-temp-ctl.timer   # re-arms 2 min after boot
   ipmitool sdr type temperature | grep -E "Exhaust|0Eh|0Fh"
   ssh wyatt@192.168.0.127 uptime   # docker01
   ssh wyatt@192.168.0.129 uptime   # docker02
   ```

6. **Record**: AUDIT doc entry + commit.

## Gotchas learned 2026-12-09

- Third-party PCIe cards (anything iDRAC doesn't recognize) force
  ~11,000 RPM fan baselines. Dec 9 pulled two GRID K2s; a C-Media Xonar
  DGX audio card REMAINS (operator testing it) — the fan-temp-ctl
  controller masks its effect while it sits in a slot.
- The fan controller (`fan-temp-ctl.timer`) does not survive reboot;
  systemd re-arms it 2 min post-boot. Two loud minutes per boot is the
  designed worst case.
- Front-panel power works fine; remote power needs the iDRAC env file
  staged. Do not open windows without it.
