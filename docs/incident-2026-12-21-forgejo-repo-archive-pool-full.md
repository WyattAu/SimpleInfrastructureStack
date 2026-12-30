# TrueNAS incident 2026-12-21: forgejo repo-archive cache filled the pool

- Host: truenas (192.168.0.110), pool_HDD_x2
- Status: resolved by purging the cache; root-cause prevention (cleanup cron,

  disk alert, dataset quota) is open work, tracked in maison-730 docs/23 D2/D3

## Chain of failure

1. Forgejo keeps a zip archive of every repository under

   `/data/gitea/repo-archive` (one snapshot per push). The directory had grown
   to **204.7G**, all of it regenerable.

2. The pool filled to 100%, so services writing to the forgejo data volume

   failed. `docker.service` died twice during the window.

3. Purging the archive cache returned the pool to ~91%. No repository data was

   lost: the archive directory is a cache, not the git data.

## Rule

A regenerable cache must never be allowed to consume a shared pool:

- enable forgejo's `archive_cleanup` cron with a bounded retention (30 days),
- alert at 80% pool usage, not at failure,
- give forgejo its own dataset with a quota so a cache cannot starve

  neighboring apps.

A cache that can fill the disk is a bug even when every byte is
regenerable.
