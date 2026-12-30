# Keeps root's authorized_keys in step with authorized_keys_file.
# ssh_public_keys only applies at creation (a change would replace the
# container); this pushes later changes over SSH. It replaces the file: a
# key removed from authorized_keys_file is removed from the container.
# Written to a temp file in ~/.ssh and moved into place, so a failed
# upload can't lock anyone out.
resource "null_resource" "authorized_keys" {
  depends_on = [null_resource.provision]

  triggers = {
    lxc_id   = proxmox_lxc.container.id
    keys_sha = sha256(file(var.authorized_keys_file))
  }

  connection {
    type  = "ssh"
    user  = "root"
    host  = local.container_ip
    agent = true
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
