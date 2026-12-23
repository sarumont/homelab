locals {
  listed_cluster_nodes = flatten([
    for pool in var.node_pools :
    [
      for i in range(pool.size) :
      merge(pool, {
        i  = i
        ip = cidrhost(pool.subnet, i)
        subnet1 = pool.subnet1 == null ? null : {
          ip = cidrhost(pool.subnet1, i)
          bits = pool.bitmask1
        }
        subnet2 = pool.subnet2 == null ? null : {
          ip = cidrhost(pool.subnet2, i)
          bits = pool.bitmask2
        }
        subnet3 = pool.subnet3 == null ? null : {
          ip = cidrhost(pool.subnet3, i)
          bits = pool.bitmask3
        }
      })
    ]
  ])

  node_ips = [for node in local.listed_cluster_nodes : node.ip]

  mapped_cluster_nodes = {
    for node in local.listed_cluster_nodes : "${node.name}-${node.i}" => node
  }
}

resource "random_password" "k3s-server-token" {
  length           = 32
  special          = false
  override_special = "_%@"
}

resource "proxmox_vm_qemu" "k3s-node" {
  depends_on = [
    proxmox_vm_qemu.k3s-support,
  ]

  for_each = local.mapped_cluster_nodes

  target_node = each.value.proxmox_node
  name        = "${var.cluster_name}-${each.key}"

  clone = each.value.template

  pool = var.proxmox_resource_pool

  machine            = "q35"  # required for PCI mapping
  bios               = "ovmf" # required for DKMS modules for SRVIO
  balloon            = each.value.balloon
  memory             = each.value.memory
  start_at_node_boot = true
  automatic_reboot   = true

  boot    = "order=scsi0" # has to be the same as the OS disk of the template
  scsihw  = "virtio-scsi-single"

  agent = 1
  cpu {
    cores   = each.value.cores
    sockets = each.value.sockets
  }
  serial {
    id = 0
  }
  # The provider always reads this block back with -1 (PVE default);
  # omitting it makes every plan show a spurious in-place update.
  startup_shutdown {
    order            = -1
    shutdown_timeout = -1
    startup_delay    = -1
  }
  efidisk {
    efitype = "4m"
    storage = each.value.storage_id
  }
  disks {
    scsi {
      scsi0 {
        disk {
          storage = each.value.storage_id
          size    = each.value.disk_size
        }
      }
      dynamic "scsi1" {
        for_each = each.value.longhorn_disk_size == null ? [] : [1]
        content {
          disk {
            storage = coalesce(each.value.longhorn_storage_id, each.value.storage_id)
            size    = each.value.longhorn_disk_size
            discard = true
            backup  = false # Longhorn replicates and backs up its own data
          }
        }
      }
    }
    ide {
      ide1 {
        cloudinit {
          storage = each.value.cloudinit_storage_id
        }
      }
    }
  }

  dynamic "pci" {
    for_each = each.value.pci_mappings
    content { 
      id = pci.key
      mapping_id = pci.value.mapping_id
      pcie = pci.value.pcie
      primary_gpu = pci.value.primary_gpu
      rombar = pci.value.rombar
    }
  }

  dynamic "network" {
    for_each = each.value.networks
    content { 
      id        = network.key
      bridge    = network.value.bridge
      firewall  = true
      link_down = false
      model     = "virtio"
      queues    = 0
      rate      = 0
      tag       = network.value.tag
    }
  }

  # cloudinit
  os_type    = "cloud-init"
  cicustom   = each.value.use_srvio ? "vendor=local:snippets/srvio-vm-prep.yml" : "" # /var/lib/vz/snippets/srvio-vm-prep.yml
  ciuser     = each.value.user
  ciupgrade  = each.value.ciupgrade
  ipconfig0  = "ip=${each.value.ip}/${local.lan_subnet_cidr_bitnum},gw=${var.network_gateway}"
  ipconfig1  = each.value.subnet1 == null ? null : "ip=${each.value.subnet1.ip}/${each.value.subnet1.bits}"
  ipconfig2  = each.value.subnet2 == null ? null : "ip=${each.value.subnet2.ip}/${each.value.subnet2.bits}"
  ipconfig3  = each.value.subnet3 == null ? null : "ip=${each.value.subnet3.ip}/${each.value.subnet3.bits}"
  sshkeys    = file(var.authorized_keys_file)
  nameserver = var.nameserver

  # Keys are only applied at creation; changing them on a live VM is
  # pushed over SSH (authorized_keys.tf), not by re-running cloud-init.
  lifecycle {
    ignore_changes = [sshkeys]
  }

  connection {
    type    = "ssh"
    user    = each.value.user
    host    = each.value.ip
  }

  provisioner "remote-exec" {
    inline = [
      templatefile("${path.module}/scripts/install-k3s-server.sh.tftpl", {
        mode         = "server"
        tokens       = [random_password.k3s-server-token.result]
        alt_names    = concat([local.support_node_ip], var.api_hostnames)
        server_hosts = []
        node_taints  = each.value.taints
        disable      = var.k3s_disable_components
        datastores = [{
          host     = "${local.support_node_ip}:3306"
          name     = "k3s"
          user     = "k3s"
          password = random_password.k3s-master-db-password.result
        }]
        http_proxy  = var.http_proxy
        k3s_version = var.k3s_version
      })
    ]
  }

  provisioner "remote-exec" {
    inline = [
      templatefile("${path.module}/scripts/install-iscsi-support.sh.tftpl", {})
    ]
  }

  provisioner "remote-exec" {
    inline = [
      templatefile("${path.module}/scripts/install-longhorn-support.sh.tftpl", {
        longhorn_disk = each.value.longhorn_disk_size != null
      })
    ]
  }

  provisioner "remote-exec" {
    inline = [
      templatefile("${path.module}/scripts/install-intel-gpu-support.sh.tftpl", {
        pci_mappings = each.value.pci_mappings
      })
    ]
  }

  # unattended-upgrades also installs from -updates. Create-time only:
  # existing nodes need the file copied by hand
  provisioner "file" {
    destination = "/tmp/52unattended-upgrades-local"
    source      = "${path.module}/config/52unattended-upgrades-local"
  }

  provisioner "remote-exec" {
    inline = [
      "sudo install -m 0644 -o root -g root /tmp/52unattended-upgrades-local /etc/apt/apt.conf.d/52unattended-upgrades-local",
    ]
  }

  # always reboot for good measure - 'automatic_reboot' above doesn't seem to do the trick
  provisioner "remote-exec" {
    inline = [
      "sudo shutdown -r 5"
    ]
  }
}

data "external" "kubeconfig" {
  depends_on = [
    proxmox_vm_qemu.k3s-support,
    proxmox_vm_qemu.k3s-node,
  ]

  program = [
    "/usr/bin/ssh",
    "-o UserKnownHostsFile=/dev/null",
    "-o StrictHostKeyChecking=no",
    "${local.listed_cluster_nodes[0].user}@${local.listed_cluster_nodes[0].ip}",
    "echo '{\"kubeconfig\":\"'$(sudo cat /etc/rancher/k3s/k3s.yaml | base64)'\"}'"
  ]
}

resource "null_resource" "k8s_node_cleanup" {
  for_each = local.mapped_cluster_nodes

  triggers = {
    node_name = proxmox_vm_qemu.k3s-node[each.key].name
  }

  # Drain + delete the node whenever its VM is replaced, not only when the
  # name changes. .id, not the whole resource: in-place VM updates must not
  # drain. -target this resource (not the VM) to rebuild one node.
  lifecycle {
    replace_triggered_by = [proxmox_vm_qemu.k3s-node[each.key].id]
  }

  provisioner "local-exec" {
    when    = destroy
    command = <<-EOT
      kubectl drain ${self.triggers.node_name} --ignore-daemonsets --delete-emptydir-data --force --timeout=120s
      while kubectl get volumeattachments -o json | jq -e '.items[] | select(.spec.nodeName=="${self.triggers.node_name}")' > /dev/null 2>&1; do
        echo "Waiting for volume detachments..."
        sleep 5
      done
      kubectl delete csinode ${self.triggers.node_name} --ignore-not-found
      kubectl delete node ${self.triggers.node_name}
    EOT
  }
}

# kubelet args live in a config drop-in rather than the install script so a
# change reaches existing nodes without a rebuild
resource "null_resource" "k3s_kubelet_config" {
  for_each = local.mapped_cluster_nodes

  triggers = {
    kubelet_args = join(",", var.kubelet_args)
  }

  lifecycle {
    replace_triggered_by = [proxmox_vm_qemu.k3s-node[each.key].id]
  }

  connection {
    type = "ssh"
    user = each.value.user
    host = each.value.ip
  }

  provisioner "file" {
    destination = "/tmp/50-kubelet.yaml"
    content     = jsonencode({ "kubelet-arg" = var.kubelet_args })
  }

  provisioner "remote-exec" {
    inline = [
      "sudo mkdir -p /etc/rancher/k3s/config.yaml.d",
      "sudo mv /tmp/50-kubelet.yaml /etc/rancher/k3s/config.yaml.d/50-kubelet.yaml",
      "sudo systemctl restart k3s",
    ]
  }
}
