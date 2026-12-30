# Build fabric roadmap

> **Status: ACTIVE (2026-12-19).** Owner: WyattAu estate ops.
> The operating model for estate compilation after the Dec 2026
> reqwest/axum unification campaign and compile-fabric buildout.

## Steady state (what exists and its guarantee)

| Layer | Guarantee | Enforced by |
|---|---|---|
| Dep convergence | one major per family, estate-wide | DS-2 oracle, `dep-splits.timer`, playbook |
| Compile cache | shared redis, deterministic per session | `sccache-fabric` wrapper, DS-6 toolchain gates |
| Compute fabric | board/4 + hosting01/8 dispatch before local/2 | offload-first wrapper, enrollment sync checks |
| Hygiene | no target-dir garbage survives idle | disk-janitor over symlinked roots |
| Supply chain | caret pins, no dual-shims without expiry | DS-1/DS-5 + deps-health sweep |

## Cadence

- **Weekly (automatic)**: split-detector findings (Mon 05:00), deps-health

  sweep, hakari verification in gated repos. Operator: triage findings;
  base64 0.22 first, then aes/argon2/askama.

- **Monthly**: `cargo build --timings` spot-check on a daily-driver repo;

  sccache hit-rate read; janitor disk trend.

- **Quarterly**: nightly watchlist re-eval (-Zthreads, share-generics,

  wild, cranelift); copy-inventory review; toolchain pin drift check.

## Open decisions

| Decision | Recommendation |
|---|---|
| Tachyon pre-existing issues (fmt drift, red frontend, flaky ssg test) | fix the ssg test line + standalone `cargo fmt --all` commit; frontend is its own work package |
| kiln `oauth-toolkit =0.2.2 -> 0.5` | backlog; API migration |
| ferro `crates/mobile` clippy under `--all-features` | structural: tauri-plugin-camera is cfg(mobile)-only; needs a mobile-gate-scoping ADR |
| Machine OpenSSL packaging (blocks nightjar, ferro test-links, CivitForge overrides) | root fix, needs sudo |

## Frontiers (ranked)

1. **CI cache unification**: sccache GHA backend wired into

   `rust-kit.yml` (landed with this roadmap's cycle); self-hosted
   runners join the redis when provisioned.

2. **Machine packaging fix**: deletes the vendored-build workaround

   class across three victim repos.

3. **os-core Phase B**: kernel-native compilation over the distccd

   protocol; cap-token auth; proof-carrying artifacts; a53 tranche;
   PTP as estate time authority.

## 30-day signals

- split-detector: zero NEW families beyond the 98 baseline
- sccache hit rate > 70% on daily-driver repos after warmup
- janitor: target roots flat week-over-week
- next dep major lands via playbook in one session, no fan-out
- board compiles estate units with zero dispatch timeouts

## Incident ledger pointer

Dec 2026 incidents (board firewalld reload outage, NAS apps churn,
headscale postgres loss) are filed via `estate-registries`
`mk_incidents.py` per EP-5. Runbook: this repo's
`docs/disaster-recovery-runbook.md`.
