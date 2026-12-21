# Incident 2026-12-21: public forge hostname served by two flapping backends

- Host: truenas (192.168.0.110) fronted by a Cloudflare tunnel
- Status: mitigation is to run exactly one connector

## Symptom

The public hostname (`forgejo.wyattau.com`) returned inconsistent results:
some repositories 404'd that should exist, while the LAN endpoint
(`192.168.0.110:3000`) answered consistently. Two connectors were attached to
the same tunnel and flapped between different backend states, so the same
request could be served by either one.

## Rule

One tunnel, one connector, one backend state. When a public endpoint
disagrees with the LAN endpoint, suspect duplicate connectors before
suspecting the application. Verify with the tunnel's own connector list and
remove stale connectors; never debug the app against a flapping edge.
