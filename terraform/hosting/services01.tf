# ===================================================================
# services01 — the estate services VM (migration target)
# ===================================================================
# Receives every service stack currently on TrueNAS (192.168.0.110):
# tunnel, proxy/traefik, iam/keycloak, forgejo, monitoring, apps.
# Plan: docs/plans/nas-services-migration.md
#
# Pattern: same as docker01/tradebot — clone from the Ubuntu 24.04
# template, cloud-init snippet deployed by ops tooling, docker-ce +
# ufw installed by cloud-init (runcmd, idempotent on re-run).

resource "proxmox_virtual_environment_vm" "services01" {
  name      = "services01"
  node_name = var.pve_node
  vm_id     = 165

  clone {
    vm_id = var.template_vm_id
    full  = true
  }

  agent {
    enabled = true
  }

  stop_on_destroy = true

  cpu {
    cores = 8
    type  = "host"
  }

  memory {
    dedicated = 20480 # 20G — services stack sizing (plan doc)
    floating  = 8192  # ballooning floor
  }

  disk {
    datastore_id = "local-zfs"
    size         = 400
    interface    = "scsi0"
  }

  network_device {
    bridge   = "vmbr0"
    firewall = false
  }

  operating_system {
    type = "l26"
  }

  serial_device {}

  boot_order = ["scsi0"]

  initialization {
    datastore_id = var.snippet_datastore

    dns {
      domain  = var.search_domain
      # Gateway resolver: the router filters external port-53 from this
      # VM (observed 2026-12-17) while forwarding via 192.168.0.1 works.
      servers = ["192.168.0.1"]
    }

    ip_config {
      ipv4 {
        address = "192.168.0.136/24"
        gateway = "192.168.0.1"
      }
    }

    # cloud-init user data managed OUT of terraform state (bpg file
    # read-back breaks on this PVE build) — deployed by
    # ops/hosting/deploy-cloudinit.sh to /var/lib/vz/snippets/.
    user_data_file_id = "local:snippets/services01-user-data.yaml"
  }

  lifecycle {
    ignore_changes = [clone]
  }
}

output "services01_ip" {
  value = "192.168.0.135"
}
