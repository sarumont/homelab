locals {
  # First NIC IP (without CIDR) used for SSH connection
  primary_ip = split("/", var.networks[0].ip)[0]
  subnet_bits = split("/", var.networks[0].ip)[1]

  # Build ipconfig0..ipconfig3 from networks list
  ipconfigs = {
    for i, net in var.networks : "ipconfig${i}" =>
      net.gateway != "" ? "ip=${net.ip},gw=${net.gateway}" : "ip=${net.ip}"
  }

  install_docker  = var.docker_compose_content != null
  compose_content = local.install_docker ? var.docker_compose_content : ""

  setup_script = templatefile("${path.module}/templates/setup.sh.tftpl", {
    timezone          = var.timezone
    nfs_mounts        = var.nfs_mounts
    directories       = var.directories
    sysctl_settings   = var.sysctl_settings
    install_intel_gpu = var.install_intel_gpu
    install_docker    = local.install_docker
  })
}

resource "proxmox_vm_qemu" "vm" {
  target_node  = var.proxmox_nodes == null ? var.proxmox_node : null
  target_nodes = var.proxmox_nodes
  name         = var.hostname

  clone = var.template

  cpu {
    cores = var.cores
  }
  memory  = var.memory
  machine = var.machine != "" ? var.machine : null
  bios    = var.bios
  start_at_node_boot = true
  scsihw  = "virtio-scsi-single"
  boot    = "order=scsi0"
  agent   = 1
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

  # Only relevant for UEFI boot - declaring this unconditionally for
  # seabios VMs (the default) caused terraform to want to add it to
  # already-applied seabios VMs, forcing a destroy/recreate of the
  # whole VM the next time their provider version changed (a schema
  # difference between provider builds surfaced this as "must add
  # efidisk, forces replacement" against real, already-running state).
  dynamic "efidisk" {
    for_each = var.bios == "ovmf" ? [1] : []
    content {
      efitype = "4m"
      storage = var.efi_storage_id != "" ? var.efi_storage_id : var.storage_id
    }
  }

  disks {
    scsi {
      scsi0 {
        disk {
          storage = var.storage_id
          size    = var.disk_size
        }
      }
    }
    ide {
      ide1 {
        cloudinit {
          storage = var.cloudinit_storage_id
        }
      }
    }
  }

  dynamic "network" {
    for_each = { for i, net in var.networks : i => net }
    content {
      id       = network.key
      bridge   = network.value.bridge
      firewall = true
      model    = "virtio"
      tag      = network.value.tag > 0 ? network.value.tag : null
    }
  }

  dynamic "pci" {
    for_each = { for i, d in var.pci_devices : i => d }
    content {
      id          = pci.key
      mapping_id  = pci.value.mapping_id
      raw_id      = pci.value.raw_id
      pcie        = pci.value.pcie
      rombar      = pci.value.rombar
      primary_gpu = pci.value.primary_gpu
    }
  }

  dynamic "usb" {
    for_each = { for i, d in var.usb_devices : i => d }
    content {
      id         = usb.key
      device_id  = usb.value.device_id
      mapping_id = usb.value.mapping_id
      usb3       = usb.value.usb3
    }
  }

  # cloud-init
  os_type    = "cloud-init"
  ciuser     = var.user
  ipconfig0  = lookup(local.ipconfigs, "ipconfig0", null)
  ipconfig1  = lookup(local.ipconfigs, "ipconfig1", null)
  ipconfig2  = lookup(local.ipconfigs, "ipconfig2", null)
  ipconfig3  = lookup(local.ipconfigs, "ipconfig3", null)
  sshkeys    = file(var.authorized_keys_file)
  nameserver = var.nameserver

  # Keys are only applied at creation; changing them on a live VM is
  # pushed over SSH (authorized_keys.tf), not by re-running cloud-init.
  lifecycle {
    ignore_changes = [sshkeys]
  }
}

resource "null_resource" "provision" {
  depends_on = [proxmox_vm_qemu.vm]

  triggers = {
    vm_id       = proxmox_vm_qemu.vm.id
    compose_sha = sha256(local.compose_content)
    env_sha     = sha256(jsonencode(var.env_vars))
    setup_sha   = sha256(local.setup_script)
  }

  connection {
    type = "ssh"
    user = var.user
    host = local.primary_ip
  }

  # Push and run setup script
  provisioner "file" {
    destination = "/tmp/setup.sh"
    content     = local.setup_script
  }

  provisioner "remote-exec" {
    inline = [
      "chmod +x /tmp/setup.sh",
      "sudo /tmp/setup.sh",
      "rm /tmp/setup.sh",
    ]
  }

  # Reboot to load any new kernel/firmware (e.g. Intel GPU drivers)
  provisioner "remote-exec" {
    inline = ["sudo shutdown -r +1 || true"]
  }
}

# Skipped entirely when docker_compose_content is null.
resource "null_resource" "deploy" {
  count      = local.install_docker ? 1 : 0
  depends_on = [null_resource.provision]

  triggers = {
    vm_id       = proxmox_vm_qemu.vm.id
    compose_sha = sha256(local.compose_content)
    env_sha     = sha256(jsonencode(var.env_vars))
    setup_sha   = sha256(local.setup_script)
  }

  connection {
    type    = "ssh"
    user    = var.user
    host    = local.primary_ip
    timeout = "5m"
  }

  # 1. Push docker-compose.yml
  provisioner "file" {
    destination = "/tmp/docker-compose.yml"
    content     = local.compose_content
  }

  provisioner "remote-exec" {
    inline = [
      "sudo mv /tmp/docker-compose.yml /opt/docker/docker-compose.yml",
    ]
  }

  # 2. Push .env (even if empty, to clear stale vars)
  provisioner "file" {
    destination = "/tmp/docker.env"
    content     = join("\n", [for k, v in var.env_vars : "${k}=${v}"])
  }

  provisioner "remote-exec" {
    inline = [
      "sudo mv /tmp/docker.env /opt/docker/.env",
      "sudo chmod 600 /opt/docker/.env",
    ]
  }

  # 3. Start the stack
  provisioner "remote-exec" {
    inline = [
      "cd /opt/docker && sudo docker compose up -d --remove-orphans",
    ]
  }
}
