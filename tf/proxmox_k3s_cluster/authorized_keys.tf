# Keeps each node's authorized_keys in step with authorized_keys_file.
# sshkeys (cloud-init) only applies at creation (ignore_changes on the
# VMs); these push later changes from the machine running tofu, via its
# ssh-agent. They replace the file: a key removed from
# authorized_keys_file is removed from the node. Not durable against
# cloud-init: if a node's cloud-init drive is regenerated (e.g. an
# ipconfig change), cloud-init re-adds the keys it was created with on
# the next boot.
#
# The keys are streamed into ~/.ssh, checked against their sha256 and
# with ssh-keygen, then moved into place, so a bad or cut-off upload
# never replaces the live file. ssh failures (exit 255) are retried for
# up to 15 minutes, which covers the reboot a new machine schedules
# right after provisioning; anything else fails at once. Host keys
# aren't checked, as for data.external.kubeconfig in proxmox_k3s_cluster.
locals {
  # blank and # lines, or a public key (optionally behind options)
  authorized_keys_valid = !strcontains(file(var.authorized_keys_file), "\r") && alltrue([
    for line in split("\n", file(var.authorized_keys_file)) :
    can(regex("^\\s*(#.*)?$", line)) || can(regex("(^| )(ssh-[a-z0-9]+|ecdsa-sha2-nistp(256|384|521)|sk-[a-z0-9.@-]+|[a-z0-9-]+-cert-v01@openssh\\.com) AAAA[0-9A-Za-z+/]+=*( |$)", line))
  ])

  authorized_keys_push = <<-EOT
    remote="cd && umask 077 && mkdir -p .ssh && cat > .ssh/authorized_keys.sync && echo '$SHA  .ssh/authorized_keys.sync' | sha256sum -c --status && ssh-keygen -lf .ssh/authorized_keys.sync > /dev/null && mv .ssh/authorized_keys.sync .ssh/authorized_keys || { rm -f .ssh/authorized_keys.sync; exit 1; }"
    deadline=$((SECONDS + 900))
    while :; do
      ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$TARGET" "$remote" < "$KEYS"
      rc=$?
      [ "$rc" -eq 255 ] || exit "$rc"
      [ "$SECONDS" -lt "$deadline" ] || { echo "authorized_keys: no ssh to $TARGET for 15m" >&2; exit 1; }
      sleep 10
    done
  EOT
}

resource "null_resource" "k3s_node_authorized_keys" {
  for_each = local.mapped_cluster_nodes

  triggers = {
    keys_sha = sha256(file(var.authorized_keys_file))
    target   = "${each.value.user}@${each.value.ip}"
  }

  lifecycle {
    # vmid, not id: id includes the node, so it changes on live migration
    replace_triggered_by = [proxmox_vm_qemu.k3s-node[each.key].vmid]

    precondition {
      condition     = local.authorized_keys_valid
      error_message = "authorized_keys_file must hold OpenSSH public keys (plus blank or # lines), with LF line endings."
    }
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    environment = {
      TARGET = "${each.value.user}@${each.value.ip}"
      KEYS   = var.authorized_keys_file
      SHA    = sha256(file(var.authorized_keys_file))
    }
    command = local.authorized_keys_push
  }
}

resource "null_resource" "k3s_support_authorized_keys" {
  depends_on = [null_resource.k3s_nginx_config, null_resource.k3s_db_backup]

  triggers = {
    keys_sha = sha256(file(var.authorized_keys_file))
    target   = "${var.support_node_settings.user}@${local.support_node_ip}"
  }

  lifecycle {
    # vmid, not id: id includes the node, so it changes on live migration
    replace_triggered_by = [proxmox_vm_qemu.k3s-support.vmid]

    precondition {
      condition     = local.authorized_keys_valid
      error_message = "authorized_keys_file must hold OpenSSH public keys (plus blank or # lines), with LF line endings."
    }
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    environment = {
      TARGET = "${var.support_node_settings.user}@${local.support_node_ip}"
      KEYS   = var.authorized_keys_file
      SHA    = sha256(file(var.authorized_keys_file))
    }
    command = local.authorized_keys_push
  }
}
