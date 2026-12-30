locals {
  support_node_ip = cidrhost(var.control_plane_subnet, 0)
}

locals {
  lan_subnet_cidr_bitnum = split("/", var.lan_subnet)[1]
}

resource "proxmox_pool" "k3s-resource-pool" {
  poolid = var.proxmox_resource_pool
  comment = "Resource pool for k3s cluster. Managed by Terraform"
}

resource "proxmox_vm_qemu" "k3s-support" {
  depends_on = [
    proxmox_pool.k3s-resource-pool,
  ]
  target_nodes = var.support_node_settings.proxmox_nodes
  name         = join("-", [var.cluster_name, "support"])

  clone = var.node_template

  pool = var.proxmox_resource_pool

  balloon            = var.support_node_settings.balloon
  memory             = var.support_node_settings.memory
  start_at_node_boot = true

  boot    = "order=scsi0" # has to be the same as the OS disk of the template
  scsihw  = "virtio-scsi-single"

  agent = 1
  cpu {
    cores   = var.support_node_settings.cores
    sockets = var.support_node_settings.sockets
    type    = var.support_node_settings.cpu_type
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
  disks {
    scsi {
      scsi0 {
        disk {
          storage = var.support_node_settings.storage_id
          size    = var.support_node_settings.disk_size
        }
      }
    }
    ide {
      ide1 {
        cloudinit {
          storage = var.support_node_settings.storage_id
        }
      }
    }
  }

  network {
    id        = 0
    bridge    = var.support_node_settings.network_bridge
    firewall  = true
    link_down = false
    model     = "virtio"
    queues    = 0
    rate      = 0
    tag       = var.support_node_settings.network_tag
  }

  # cloudinit
  os_type = "cloud-init"
  ciuser = var.support_node_settings.user
  ciupgrade = false
  ipconfig0 = "ip=${local.support_node_ip}/${local.lan_subnet_cidr_bitnum},gw=${var.network_gateway}"
  sshkeys = file(var.authorized_keys_file)
  nameserver = var.nameserver

  # Keys are only applied at creation; changing them on a live VM is
  # pushed over SSH (authorized_keys.tf), not by re-running cloud-init.
  lifecycle {
    ignore_changes = [sshkeys]
  }

  connection {
    type = "ssh"
    user = var.support_node_settings.user
    host = local.support_node_ip
  }

  provisioner "file" {
    destination = "/tmp/mariadb.sources"
    content = templatefile("${path.module}/config/mariadb.sources.tftpl", { })
  }

  provisioner "file" {
    destination = "/tmp/install.sh"
    content = templatefile("${path.module}/scripts/install-support-apps.sh.tftpl", {
      root_password = random_password.support-db-password.result

      k3s_database = var.support_node_settings.db_name
      k3s_user     = var.support_node_settings.db_user
      k3s_password = random_password.k3s-master-db-password.result

      db_buffer_pool        = var.support_node_settings.db_buffer_pool
      db_max_connections    = var.support_node_settings.db_max_connections
      db_max_connect_errors = var.support_node_settings.db_max_connect_errors
      
      http_proxy  = var.http_proxy
    })
  }
  provisioner "remote-exec" {
    inline = [
      "chmod u+x /tmp/install.sh",
      "/tmp/install.sh",
      "rm -r /tmp/install.sh",
    ]
  }
}

resource "random_password" "support-db-password" {
  length           = 16
  special          = false
  override_special = "_%@"
}

resource "random_password" "k3s-master-db-password" {
  length           = 16
  special          = false
  override_special = "_%@"
}

resource "null_resource" "k3s_nginx_config" {

  depends_on = [
    proxmox_vm_qemu.k3s-support
  ]

  triggers = {
    config_change = filemd5("${path.module}/config/nginx.conf.tftpl")
    node_ips = join(", ", local.node_ips)
  }

  lifecycle {
    # a rebuilt VM comes up with nginx's stock config. vmid is unknown
    # whenever the VM is replaced, even if the new VM reuses it, and stays
    # put on in-place updates and live migrations (unlike id, which
    # includes the node, and the whole resource, which has a perpetual
    # in-place diff on startup settings)
    replace_triggered_by = [proxmox_vm_qemu.k3s-support.vmid]
  }

  connection {
    type = "ssh"
    user = var.support_node_settings.user
    host = local.support_node_ip
  }

  provisioner "file" {
    destination = "/tmp/nginx.conf"
    content = templatefile("${path.module}/config/nginx.conf.tftpl", {
      k3s_server_hosts = [for ip in local.node_ips :
        "${ip}:6443"
      ]
      k3s_nodes = local.node_ips
    })
  }

  provisioner "remote-exec" {
    inline = [
      "sudo mv /tmp/nginx.conf /etc/nginx/nginx.conf",
      "sudo systemctl restart nginx.service",
    ]
  }
}

locals {
  k3s_db_backup_script = templatefile("${path.module}/config/k3s-db-backup.sh.tftpl", {
    db_name  = var.support_node_settings.db_name
    push_url = var.support_node_backup_push_url
  })
}

# Daily dump of the k3s database to NFS, run on the support node itself so
# it keeps going while k3s is down
resource "null_resource" "k3s_db_backup" {
  count = var.support_node_backup_share != "" ? 1 : 0

  depends_on = [
    proxmox_vm_qemu.k3s-support
  ]

  triggers = {
    share   = var.support_node_backup_share
    script  = sha256(local.k3s_db_backup_script)
    service = filemd5("${path.module}/config/k3s-db-backup.service")
    timer   = filemd5("${path.module}/config/k3s-db-backup.timer")
  }

  lifecycle {
    replace_triggered_by = [proxmox_vm_qemu.k3s-support.vmid]
  }

  connection {
    type = "ssh"
    user = var.support_node_settings.user
    host = local.support_node_ip
  }

  provisioner "file" {
    destination = "/tmp/k3s-db-backup"
    content     = local.k3s_db_backup_script
  }

  provisioner "file" {
    destination = "/tmp/k3s-db-backup.service"
    source      = "${path.module}/config/k3s-db-backup.service"
  }

  provisioner "file" {
    destination = "/tmp/k3s-db-backup.timer"
    source      = "${path.module}/config/k3s-db-backup.timer"
  }

  provisioner "remote-exec" {
    inline = [
      # inline runs as one script and only the last exit status counts
      "set -e",
      # a freshly booted VM may still be running apt-daily. update doesn't
      # wait for the lists lock, so don't fail on it; install waits for the
      # dpkg lock and fails if the lists are unusable
      "sudo apt-get update || true",
      "sudo apt-get -o DPkg::Lock::Timeout=300 install -y nfs-common",
      "sudo mkdir -p /mnt/backups",
      "sudo umount /mnt/backups || true",
      "sudo sed -i '\\| /mnt/backups |d' /etc/fstab",
      "echo '${var.support_node_backup_share} /mnt/backups nfs defaults,_netdev,nofail 0 0' | sudo tee -a /etc/fstab",
      "sudo systemctl daemon-reload",
      "sudo mount /mnt/backups",
      "sudo install -m 0700 -o root -g root /tmp/k3s-db-backup /usr/local/sbin/k3s-db-backup",
      "sudo install -m 0644 -o root -g root /tmp/k3s-db-backup.service /tmp/k3s-db-backup.timer /etc/systemd/system/",
      "rm /tmp/k3s-db-backup /tmp/k3s-db-backup.service /tmp/k3s-db-backup.timer",
      "sudo systemctl daemon-reload",
      "sudo systemctl enable --now k3s-db-backup.timer",
    ]
  }
}
