#!/usr/bin/env python3
"""Generate / check the cloudflared tunnel config from hostname-registry.yml.

The registry (ops/hosting/hostname-registry.yml) is the single source for
public hostnames. This tool renders the tunnel's ingress section from it,
or with --check compares the live config against the registry and exits 1
on drift (run it from cron / before pushes).

Usage:
  gen-tunnel-config.py                 # print the ingress section
  gen-tunnel-config.py --check         # diff against live config on services01
"""
import subprocess
import sys

import yaml

import os
REG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "hostname-registry.yml")
SSH = ["ssh", "-o", "BatchMode=yes", "-i", "/home/wyatt/.config/opencode/keys/hosting01-deploy-ed25519", "wyatt@192.168.0.136"]
LIVE = "/opt/stacks/tunnel/config.yml"
NO_TLS = {"https-traefik"}


def registry():
    with open(REG) as f:
        return yaml.safe_load(f)["hosts"]


def render(hosts):
    out = []
    for name in sorted(hosts):
        e = hosts[name]
        out.append(f"- hostname: {e['fqdn']}")
        out.append(f"  service: {e['origin']}")
        if e["kind"] in NO_TLS:
            out.append("  originRequest:")
            out.append("    noTLSVerify: true")
    out.append("- service: http_status:404")
    return "\n".join(out)


def live_hostnames():
    cfg = subprocess.run(SSH + ["sudo cat " + LIVE], capture_output=True, text=True).stdout
    names = []
    for line in cfg.splitlines():
        line = line.strip()
        if line.startswith("- hostname:"):
            names.append(line.split(":", 1)[1].strip())
    return names


def main():
    hosts = registry()
    if "--check" in sys.argv:
        want = sorted(e["fqdn"] for e in hosts.values())
        have = sorted(live_hostnames())
        missing = [h for h in want if h not in have]
        extra = [h for h in have if h not in want]
        if missing or extra:
            print("DRIFT  missing from live:", missing)
            print("DRIFT  not in registry:", extra)
            sys.exit(1)
        print(f"OK: all {len(want)} registry hostnames are in the live tunnel")
        return
    print(render(hosts))


if __name__ == "__main__":
    main()
