# Incident: monitoring pipeline silent outage, 2026-12-27/28

## Detection
2026-12-28 ~08:45 UTC: forgejo health 429, VM /health 000 from LAN.

## Timeline (from container inspect)
- 2026-12-27 00:46 UTC: monitoring-victoriametrics exited 255 (no OOM, no
  panic in logs; host-level docker event).
- 2026-12-27 ~00:46: monitoring-alertmanager exited 0 (clean stop, same
  window); recreated on a NEW IP (172.21.0.43) on start.
- vmalert's extra_hosts pin still pointed at the old 172.16.7.201.
- vmalert kept running ~32h evaluating rules against a degraded VM and
  failing every notifier POST (context deadline exceeded).

## Root causes (two, compounding)
1. VM container exited 255 and stayed down; restart policy did not bring it
   back (policy verification pending).
2. Static extra_hosts pin defeats docker DNS: when alertmanager's IP changed,
   vmalert silently lost its notifier. Notifications were DEAD while every
   dashboard looked fine.

## Why nothing paged
The estate-watchdog timer is not deployed on any host (chezmoi change
unapplied since 2026-12-21: workstation sudo). The alert that did fire
(HostMetricsGone-class) could not be delivered: the notifier itself was the
broken path.

## Fixes applied 2026-12-28
- started VM + alertmanager containers
- re-pinned extra_hosts to the current IP; canon updated (fc1f632) with an
  inline warning about pin fragility
- verified: 30 rule groups, 0 notifier failures, 0 firing alerts

## Actions
1. [P0] Deploy estate-watchdog on an always-on host — detects VM exit within
   5 min regardless of notifier state.
2. [P0] Check victoriametrics restart policy; set unless-stopped.
3. [P1] Replace extra_hosts pins with a proper daemon DNS fix (the TrueNAS-era
   workaround may be obsolete on services01).
4. [P2] The notifier-health alert shares the notifier's delivery path — a
   self-referential gap; the external deadman is the only real cover.
