# runner01 (VM 140) — Forgejo CI runner, migrated off the NAS (2026-11-30).
#
# Why: the NAS (15 GiB RAM, 61 containers) was OOM-killing forgejo under
# CI load — the kernel killed the forgejo process to protect the node.
# The R730 (32 threads, 39 GiB) has headroom; this VM takes the runner
# workload so CI never competes with NAS memory again.
#
# ISOLATION CONTRACT (same pattern as tradebot.tf):
#   - SEPARATE guest: never shares a VM with tenant workloads (docker01).
#   - ONE NIC on the management bridge: no tenant bridge.
#   - The runner reaches forgejo (192.168.1.3:3000) cross-zone via the
#     workstation's firewalld intra-zone forward.
#   - Registration token lives ONLY in /home/wyatt/keys/ on the guest
#     (0600, read at register time) — never in this repo or cloud-init.
#
# Sizing: 6c/6G — CI jobs are small-medium (TS checks, cargo test on SIS
# crates, docker builds). Leaves the node ample headroom next to docker01
# (20 GiB) + docker02/tradebot/gpu-lab.

resource "proxmox_virtual_environment_vm" "runner01" {
  name      = "runner01"
  node_name = var.pve_node
  vm_id     = 145

  tags        = ["ci", "runner"]
  description = "Forgejo CI runner 01 — managed by Terraform (SIS terraform/hosting). Migrated off the NAS 2026-11-30 (forgejo OOM root cause)."
  on_boot     = true

  clone {
    vm_id = var.template_vm_id
    full  = true
  }

  cpu {
    cores = 6
    type  = "host"
  }

  memory {
    dedicated = 6144
    floating  = 0
  }

  agent {
    enabled = true
    trim    = true
  }

  startup {
    order      = "3"
    up_delay   = "15"
    down_delay = "30"
  }

  disk {
    datastore_id = var.datastore_id
    interface    = "scsi0"
    size         = 32
    ssd          = true
    discard      = "on"
    iothread     = true
  }

  # NIC: management bridge only. No tenant bridge by contract.
  network_device {
    bridge   = var.mgmt_bridge
    firewall = false
  }

  initialization {
    datastore_id = var.snippet_datastore

    dns {
      domain  = var.search_domain
      servers = ["1.1.1.1", "8.8.8.8"]
    }

    # DHCP on the mgmt segment (.0.x), like docker02/tradebot.
    ip_config {
      ipv4 {
        address = "dhcp"
      }
    }

    # cloud-init user data is managed OUT of terraform state (see
    # docker01.tf for the provider read-back bug). Deployed by
    # ops/hosting/deploy-cloudinit.sh to
    # /var/lib/vz/snippets/runner01-user-data.yaml.
    user_data_file_id = "local:snippets/runner01-user-data.yaml"
  }
}
