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

  network_interface {
    bridge     = "vmbr0"
    trunks     = []
    vlan_id    = null
    firewall   = false
  }

  operating_system {
    type = "l26"
  }

  serial_device {}

  boot_order = ["scsi0"]

  initialization {
    datastore_id = var.snippet_datastore
    user_data_id = "services01-user-data"
  }

  lifecycle {
    ignore_changes = [clone]
  }
}

output "services01_ip" {
  value = "192.168.0.135"
}
