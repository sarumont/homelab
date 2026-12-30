# Keeps the user's authorized_keys in step with authorized_keys_file.
# sshkeys (cloud-init) only applies at creation; this pushes later
# changes over SSH. It replaces the file: a key removed from
# authorized_keys_file is removed from the VM. Written to a temp file in
# ~/.ssh and moved into place, so a failed upload can't lock anyone out.
resource "null_resource" "authorized_keys" {
  depends_on = [null_resource.provision, null_resource.deploy]

  triggers = {
    vm_id    = proxmox_vm_qemu.vm.id
    keys_sha = sha256(file(var.authorized_keys_file))
  }

  connection {
    type = "ssh"
    user = var.user
    host = local.primary_ip
  }

  provisioner "file" {
    content     = file(var.authorized_keys_file)
    destination = "/tmp/authorized_keys.sync"
  }

  provisioner "remote-exec" {
    inline = [
      "test -s /tmp/authorized_keys.sync && mkdir -p -m 700 ~/.ssh && install -m 600 /tmp/authorized_keys.sync ~/.ssh/authorized_keys.new && mv ~/.ssh/authorized_keys.new ~/.ssh/authorized_keys && rm -f /tmp/authorized_keys.sync",
    ]
  }
}
