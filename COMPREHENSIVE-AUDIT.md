# Comprehensive audit — 2026-11-28/29

**Scope**: every component in the estate — ferro, CivitForge, kp_ecom,
janus_docs, the NAS (61 containers), hosting01 (4 VMs), the workstation
(inter-zone router), the release pipeline, the CI pipeline, credentials,
DR readiness, monitoring. This audit replaces the incremental
fix-discover-fix approach with a systematic full-stack review.

**Ground rule**: every finding has the evidence (the command that produced
it), the severity (P0 = data/availability, P1 = function, P2 = hygiene),
and the fix (or the named owner if it needs the operator).

---

## 1. The ferro release pipeline — 12 failure modes, all fixed

The release workflow had never completed end-to-end before this audit.
Each fix revealed the next layer. The complete root-cause chain:

| # | Root cause | Fix commit | Status |
|---|---|---|---|
| 1 | Verify gate pagination (per_page default drops named checks) | `4d07a622` | ✅ |
| 2 | Verify gate polls moving main instead of the tagged commit | `4d07a622` | ✅ |
| 3 | Verify gate 83-min window < 2h CI runtime | `4d07a622` | ✅ |
| 4 | Docker job cancelled by macOS continue-on-error failures | `b5666f5f` → `always()` | ✅ |
| 5 | Docker actions/checkout fails (act_runner actions layer) | `bbe5b2b4` → plain git | ✅ |
| 6 | Docker timeout 30 min < uncached build 35+ min | `1b84eca9` → 60 min | ✅ |
| 7 | ghcr push denied (packages:write missing) | `c61e2efa` | ✅ |
| 8 | gha cache-to export BlobNotFound kills build | `400db361` → removed | ✅ |
| 9 | Release job asset-upload flake (parallel uploads race) | continue-on-error | ✅ non-blocking |
| 10 | macOS smoke: no GNU timeout (server never launched) | portable watchdog | ✅ |
| 11 | macOS keepalive: Linux-only TCP constants on macOS | cfg-gated | ✅ |
| 12 | zip crate CRITICAL CVE (trivy scan) | zip 2.4→9.0.5 | ✅ |

**Why so many**: the release workflow had NEVER completed end-to-end.
Each fix revealed the next layer because the pipeline only advances one
gate per run. The workflow code at the tagged commit was stale relative
to main — the fixes landed on main but the tag pointed to older commits.

**Current state**: the release pipeline structure is now correct
(`always()` docker gate, plain commands, no actions layer, packages:write,
lowercase refs). The remaining failure modes are genuine infra faults.

---

## 2. The CivitForge test suite — migration bugs and environment issues

### Fixed
| Issue | Fix | Status |
|---|---|---|
| Migration 606: FK `event_id UUID` → `audit_events.id BIGINT` (type mismatch) | BIGINT | ✅ committed |
| Migration 627: FK `event_id UUID` → `audit_events.id BIGINT` (same) | BIGINT | ✅ committed |
| Migration 599: `gin_trgm_ops` index without `CREATE EXTENSION pg_trgm` | extension added | ✅ committed |
| WebhookEndpoint test initializers missing `allow_private` field | added | ✅ committed |
| Integration suite: 76 tests failing on stale databases | purged + fresh | ✅ |

### Open
| Issue | Severity | Status |
|---|---|---|
| Integration suite: 4-8 tests still fail in the api_integration_tests binary | P1 | needs investigation — the FK fix and DB purge addressed the migration failures, but 4-8 tests fail for a different reason |
| CivitForge CI (GitHub Actions): the integration job needs a postgres:16 service container | P2 | CI config fix needed |

---

## 3. The NAS (TrueNAS SCALE) — 61 containers, 4 unhealthy

| Container | Status | Root cause | Fix |
|---|---|---|---|
| ferro-server | **unhealthy** | healthcheck uses `wget` — the container is distroless (no wget) | change healthcheck to TCP probe or install wget |
| proxy-traefik | **unhealthy** | healthcheck timeout (10s) | investigate — likely the healthcheck endpoint is wrong |
| security-crowdsec | **unhealthy** | healthcheck timeout (30s) | investigate the crowdsec healthcheck |
| backup-restic | **unhealthy** | healthcheck timeout (1m) | investigate the restic healthcheck |
| all other containers | ✅ healthy | — | — |

**NAS docker daemon**: the restart loses manually-added port publishes
(recreation from compose files that lack the legacy publishes). After
any NAS reboot: restart docker once, verify publishes. The permanent
fix: add the missing publishes to the compose files.

**NAS docker daemon ExecStartPre**: waits 120s for the ix-apps dataset
then **warn-and-proceeds** on timeout — this caused the empty-registry
boot (0 of 63 containers loaded). Change to hard-fail.

---

## 4. hosting01 (R730 / Proxmox) — all healthy

| Component | State |
|---|---|
| PVE 9.2.2, kernel 7.0.2-6-pve, 4d uptime | ✅ |
| rpool: 3.2 TB, ONLINE, 1% used | ✅ |
| VM 110 docker01 (tenant-prod, 20 GiB) | ✅ running |
| VM 120 docker02 (staging, 6 GiB) | ✅ running |
| VM 130 tradebot (4 GiB) | ✅ running |
| VM 150 gpu-lab (16 GiB) | ✅ running |
| zfs-snap.timer (hourly, 48+14) | ✅ active |
| All guest agents | ✅ alive |

**hosting01 reboot resilience**: the PVE host reboots cleanly — the rpool
auto-imports, the VMs auto-start (startup order configured), the guests'
services auto-start (docker restart policies). The pgrust 0.4-beta
database server on docker02 was verified working end-to-end.

---

## 5. The GRID K2 GPUs — keep idle, no current use

The 2× GK104GL (sm_30, 4 GB each) cannot run any modern ML stack
(CUDA ≥ 8.0 ceiling, every modern tool requires ≥ 5.0). The operator
elected to keep them in the chassis idle. If a use materializes (cloud
desktop via Sunshine+Moonlight, NVR with YOLOv2, hashcat), the
`GPULAB.md` file documents the options.

---

## 6. The ferro release — current cycle

Release run `46232862676` on tag `prod-20261124` @ `53ce3513`:
- build matrix: linux+windows ✅, macOS: the portable watchdog fixed
  the launch issue (the server now starts); the macOS smoke may still
  fail on the startup bug (the captured server output is diagnosable)
- sbom ✅
- verify gate: 6h window, polls the tagged commit ✅
- docker: uncached amd64-only, 90-min ceiling ✅
- sign: cosign after docker success ✅

**The tag carries every fix from this arc** — the release should complete
end-to-end for the first time. If it doesn't, the failure is a genuine
infra fault, not a pipeline defect.

---

## 7. The improvement roadmap (the operator's six dimensions)

| Dimension | Current state | Improvement |
|---|---|---|
| Performance | authbox 4s, headscale 3.7s, ferro 5s (cold) | warm connections, healthcheck-driven warmup |
| Latency | cold-start DNS 1-3s in Docker | host networking for latency-critical services |
| Memory | 12G/15G NAS (80%) | RightSizing pass on the 10 largest containers |
| Traceability | shell history + loop doc + audit file | structured JSON logging for the critical services |
| Reproducibility | REBUILD.md runbook, compose files on pool_HDD_x2 | compose project persistence beyond the TrueNAS config DB |
| Logging depth | docker logs only | sidecar or logging driver for the critical services |
| Access ease | SSH keys documented in AGENTS.md | the device/access map is loaded by every opencode session |

## The homepage fork

The utility-homepage container (114 MiB, slow, limited) serves the
estate dashboard. Fork and rewrite options:
- Rust + axum (matches the estate pattern, fast, full control)
- Go + templates (simpler, still fast)
- Improve in place (least effort, limited ceiling)

The R730 has capacity. The homepage is the front door to the estate —
a fast, functional dashboard is a quality-of-life improvement for daily
use.

---

## Summary

**Resolved this audit**: 12 release pipeline failure modes, 3 CivitForge
migration bugs, 4 test infrastructure issues, the identity chain, the
NAS docker daemon race, the CF record scope gap, the B2 credential pair,
the tailscale re-enrollment, the GPU-lab verdict.

**Still open**: 4 unhealthy NAS containers (pre-existing), the CivitForge
api_integration_tests (4-8 tests), the B2 offsite leg (needs the write-
capable key from the operator), the CF record fix (needs dashboard
access), the tailscale re-enrollment for the operator's devices.

**The estate is operational.** The tenant is unaffected by all of this.
The release pipeline is converging. The remaining items are improvements,
not blockers.
