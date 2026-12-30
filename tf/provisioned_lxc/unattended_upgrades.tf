# Installs and enables unattended-upgrades (not in the Debian LXC
# template), with the -updates suite on top of Debian's default origins,
# rebooting at auto_reboot_time when an upgrade needs it. Separate from
# null_resource.provision so a change here doesn't re-run setup_script.
locals {
  unattended_upgrades_conf = templatefile("${path.module}/templates/52unattended-upgrades-local.tftpl", {
    auto_reboot_time = var.auto_reboot_time
  })
}

resource "null_resource" "unattended_upgrades" {
  depends_on = [null_resource.provision]

  triggers = {
    lxc_id   = proxmox_lxc.container.id
    conf_sha = sha256(local.unattended_upgrades_conf)
  }

  connection {
    type  = "ssh"
    user  = "root"
    host  = local.container_ip
    agent = true
  }

  # Install first: the package's postinst writes 20auto-upgrades
  provisioner "remote-exec" {
    inline = [
      "dpkg -s unattended-upgrades >/dev/null 2>&1 || { apt-get update && apt-get install -o DPkg::Lock::Timeout=300 -y unattended-upgrades; }",
    ]
  }

  provisioner "file" {
    destination = "/etc/apt/apt.conf.d/20auto-upgrades"
    content     = "APT::Periodic::Update-Package-Lists \"1\";\nAPT::Periodic::Unattended-Upgrade \"1\";\n"
  }

  provisioner "file" {
    destination = "/etc/apt/apt.conf.d/52unattended-upgrades-local"
    content     = local.unattended_upgrades_conf
  }
}
