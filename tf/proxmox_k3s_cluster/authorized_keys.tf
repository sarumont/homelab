# Keeps each node's authorized_keys in step with authorized_keys_file.
# sshkeys (cloud-init) only applies at creation; these push later
# changes over SSH. They replace the file: a key removed from
# authorized_keys_file is removed from the node. Written to a temp file
# in ~/.ssh and moved into place, so a failed upload can't lock anyone
# out.
locals {
  authorized_keys_install = "test -s /tmp/authorized_keys.sync && mkdir -p -m 700 ~/.ssh && install -m 600 /tmp/authorized_keys.sync ~/.ssh/authorized_keys.new && mv ~/.ssh/authorized_keys.new ~/.ssh/authorized_keys && rm -f /tmp/authorized_keys.sync"
}

resource "null_resource" "k3s_node_authorized_keys" {
  for_each = local.mapped_cluster_nodes

  triggers = {
    vm_id    = proxmox_vm_qemu.k3s-node[each.key].id
    keys_sha = sha256(file(var.authorized_keys_file))
  }

  connection {
    type = "ssh"
    user = each.value.user
    host = each.value.ip
  }

  provisioner "file" {
    content     = file(var.authorized_keys_file)
    destination = "/tmp/authorized_keys.sync"
  }

  provisioner "remote-exec" {
    inline = [local.authorized_keys_install]
  }
}

resource "null_resource" "k3s_support_authorized_keys" {
  depends_on = [null_resource.k3s_nginx_config, null_resource.k3s_db_backup]

  triggers = {
    vm_id    = proxmox_vm_qemu.k3s-support.id
    keys_sha = sha256(file(var.authorized_keys_file))
  }

  connection {
    type = "ssh"
    user = var.support_node_settings.user
    host = local.support_node_ip
  }

  provisioner "file" {
    content     = file(var.authorized_keys_file)
    destination = "/tmp/authorized_keys.sync"
  }

  provisioner "remote-exec" {
    inline = [local.authorized_keys_install]
  }
}
