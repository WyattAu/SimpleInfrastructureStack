# services01 mass container stop after traefik memcg OOM - 2026-12-24 ~05:53-05:56 UTC

## Timeline (UTC)

- 05:53:47 - kernel: `runc:[2:INIT] invoked oom-killer`

  `constraint=CONSTRAINT_MEMCG oom_memcg=/system.slice/docker-29e7c9f5...scope`
  `Killed process 1780436 (traefik) anon-rss: 241MB` - traefik hit its
  container memory cgroup limit.

- ~05:56 - mass stop: all user-defined networks pruned/stale and **76

  containers across every stack exited** (mix of 255/143/128/1); only
  crash-loopers kept churning (restartCount 1400+ predates this).

- ~06:00-06:30 - manual recovery: per-stack `docker compose up -d`

  restored 63 containers; forgejo networks recreated by hand
  (`data_net`, `backend_net` are external).

- Same window: three parallel kit-rust cargo builds (opphub CI,

  hosting01-kit-c runner, capacity 3) ran on hosting01 - the same
  physical host as VM 165 (services01).

## Root cause chain

1. hosting01 resource contention: 3 concurrent cargo builds + VM 165.
2. VM memory squeeze -> traefik's container memcg hit its cap -> kernel

   OOM killed traefik.

3. Cascade to a mass stop: the mechanism for the OTHER containers'

   exit is not fully captured (no stop/prune events in the daemon
   journal for the window; docker events are ephemeral). The
   tini `forwarding signal: Operation not permitted` FATALs suggest a
   docker-wide stop/kill sweep.

## Prevention / follow-ups

- [ ] traefik: raise or remove its memcg cap (241MB anon at kill is

  small - the cap is the problem, not the usage); investigate the
      leak if it recurs.

- [ ] CI runner capacity: stagger or reduce to 2 concurrent jobs while

  VM 165 (12GB) shares hosting01 with heavy builds; or give VM 165
      more RAM (PVE config).

- [ ] alertkit: memory-pressure + container-death alerts for

  services01 (fleet timer already exists for host metrics).

- [ ] External docker networks (data_net, backend_net, ...) are prune-

  vulnerable: stacks must tolerate recreation (`compose up -d`
      after `docker network create`) - verified working for forgejo.

## Recovery record

Per-stack `compose up -d` restored 63 containers; forgejo required
manual `docker network create data_net backend_net` first (external
networks). opphub CI runs 99239/100403 green before + after recovery.
