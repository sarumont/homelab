# Keeps root's authorized_keys in step with authorized_keys_file.
# ssh_public_keys only applies at creation (ignore_changes in main.tf; a
# change would replace the container); this pushes later changes from
# the machine running tofu, via its ssh-agent. It replaces the file: a
# key removed from authorized_keys_file is removed from the container.
#
# The keys are streamed into ~/.ssh, checked with ssh-keygen and moved
# into place, so a bad or partial upload never replaces the live file.
# ssh connection failures (exit 255) are retried, which covers the
# reboot after a new container's NFS feature flag is set; anything else
# fails at once.
resource "null_resource" "authorized_keys" {
  depends_on = [null_resource.provision]

  triggers = {
    keys_sha = sha256(file(var.authorized_keys_file))
  }

  lifecycle {
    # vmid, not id: id includes the node, so it changes on migration
    replace_triggered_by = [proxmox_lxc.container.vmid]

    precondition {
      condition = !strcontains(file(var.authorized_keys_file), "\r") && alltrue([
        for line in compact(split("\n", file(var.authorized_keys_file))) :
        can(regex("^(ssh-(ed25519|rsa)|ecdsa-sha2-nistp(256|384|521)|sk-[a-z0-9.@-]+) AAAA[0-9A-Za-z+/]+=*( .*)?$", line))
      ])
      error_message = "authorized_keys_file must hold one OpenSSH public key per line, with LF line endings."
    }
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    environment = {
      TARGET = "root@${local.container_ip}"
      KEYS   = var.authorized_keys_file
    }
    command = <<-EOT
      for i in $(seq 30); do
        ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$TARGET" \
          'umask 077 && mkdir -p ~/.ssh && cat > ~/.ssh/authorized_keys.sync && ssh-keygen -lf ~/.ssh/authorized_keys.sync > /dev/null && mv ~/.ssh/authorized_keys.sync ~/.ssh/authorized_keys || { rm -f ~/.ssh/authorized_keys.sync; exit 1; }' \
          < "$KEYS"
        rc=$?
        [ "$rc" -eq 255 ] || exit "$rc"
        sleep 10
      done
      exit 1
    EOT
  }
}
