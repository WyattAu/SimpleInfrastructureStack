# Incident 2026-12-18: mass SIGSTOP by nice class froze the desktop

- Host: this workstation
- Status: resolved by resuming the stopped processes; the practice is banned

## What happened

To quiet low-priority work, processes were SIGSTOP-ed by nice class. On this
box the legacy `-4` nice population is the **entire desktop session** -
terminals, apps, portals - not batch compute. The desktop froze, twice.

## Rule

Never freeze processes by nice value.

- Identify batch work by its worker binary (rustc, miri, lake, ...), never by

  priority class.

- For low-impact background work use an idle IO class

  (`ionice -c3`), which needs no process to be stopped.

- A stopped process cannot log, cannot finish, and cannot tell you what it

  was: prefer every reversible lever over SIGSTOP.
