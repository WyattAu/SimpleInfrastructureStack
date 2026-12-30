# UPS readiness package (pre-staged 2026-12-06)

## Purchase spec (the one decision needed)

One rack/tower line-interactive UPS for the .0.x rack: NAS + R730 + network gear.

| Requirement | Why |
|---|---|
| 2200-3000 VA / 1800-2700 W | R730 (idle ~350 W, peaks 600 W under CI) + TrueNAS (~150 W) + switch/router (~50 W) with headroom |
| USB **or** Ethernet monitoring | NUT talks `usbhid-ups` (USB) or `snmp-ups` (NMC) - all three brands below supported |
| Rack rails (or tower + shelf) | matches the current layout |
| Pure sine wave preferred | the R730's PSUs tolerate simulated sine, but online double-conversion removes the variable |

Candidates (any one):

- **Eaton 5P 1550i Rack** / 5P 2200 - quiet, NUT-friendly, mid-price
- **APC SMT2200R / SMC2200R2** (SmartConnect) - NUT `usbhid-ups` ✓
- **CyberPower PR2200/PR3000** - best W-per-price, NUT `usbhid-ups` ✓

Runtime target: 10-15 min at measured load - enough for the staged sequence:
tenant VMs (docker01 first) -> hosting01 -> TrueNAS last (it holds the final B2 push).

## What is already staged (Appendix A of STABILITY-AUDIT.md)

- NUT architecture: NAS = `upsd` master + `upsmon` master; hosting01 = `upsmon` client

  (shuts down its VMs gracefully first); docker VMs = `upsmon` clients via the NAS.

- Shutdown ladder: docker01 -> docker02/runner01/tradebot -> hosting01 -> TrueNAS (last,

  after its final B2 offsite push).

- What lands here when the unit arrives: drop the generated NUT configs, plug USB into

  the NAS, `midclt` service enable nut, then the poller/watchdogs pick up battery events
  through the existing alert path (no new plumbing needed).

## Post-install verification (run before calling it done)

1. `upsc ups@localhost` shows online, on battery test pulls real runtime.
2. Pull the wall plug for 60 s: NUT flags OB (on battery) -> poller -> ntfy page received.
3. Low-battery trigger: force `upsmon -c fsd` in a window -> full graceful ladder completes,

   every box comes back clean.
