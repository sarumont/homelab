# unattended-upgrades (enabled in the Ubuntu template) also installs from
# -updates, and reboots at auto_reboot_time when an upgrade needs it.
# Separate from null_resource.provision so a change here doesn't re-run
# setup or reboot the VM.
locals {
  unattended_upgrades_conf = templatefile("${path.module}/templates/52unattended-upgrades-local.tftpl", {
    auto_reboot_time = var.auto_reboot_time
  })
}

resource "null_resource" "unattended_upgrades" {
  depends_on = [null_resource.provision]

  triggers = {
    # vmid, not id: id includes the node, so it changes on live migration
    vmid     = proxmox_vm_qemu.vm.vmid
    conf_sha = sha256(local.unattended_upgrades_conf)
  }

  # timeout: on a new VM, provision's pending reboot blocks non-root SSH
  connection {
    type    = "ssh"
    user    = var.user
    host    = local.primary_ip
    timeout = "5m"
  }

  provisioner "file" {
    destination = "/tmp/52unattended-upgrades-local"
    content     = local.unattended_upgrades_conf
  }

  provisioner "remote-exec" {
    inline = [
      "dpkg -s unattended-upgrades >/dev/null 2>&1 || sudo apt-get install -o DPkg::Lock::Timeout=300 -y unattended-upgrades",
      "sudo install -m 0644 -o root -g root /tmp/52unattended-upgrades-local /etc/apt/apt.conf.d/52unattended-upgrades-local",
      "rm /tmp/52unattended-upgrades-local",
    ]
  }
}
