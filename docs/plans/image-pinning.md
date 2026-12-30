# Image pinning: record digests, alert on drift

EIR's tag GC has already orphaned live pins (postgres:17-alpine vanished while
stacks referenced it; ferro's prod-20260905 tag disappeared). A tag is a mutable
pointer; the digest is the content.

## Practice

1. **Record**: `ops/hosting/state/services01-image-digests-<date>.txt` holds

   `image:tag image@sha256:...` for everything running (43 images, 2026-12-22).

2. **Diff**: the next snapshot is diffed against the previous; any line whose

   digest changed without a deliberate upgrade is an incident (silent upstream
   mutation or a compromised tag).

3. **Pin when it matters**: compose files may use `image@sha256:...` for

   critical services (forgejo, postgres, keycloak, traefik).

4. **Vendor**: critical images are mirrored into EIR *with* their digest, and the

   mirror is checked by this same diff (EIR GC is the known failure mode).
