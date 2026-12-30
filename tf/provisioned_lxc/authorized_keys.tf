# Keeps root's authorized_keys in step with authorized_keys_file.
# ssh_public_keys only applies at creation (ignore_changes in main.tf; a
# change would replace the container); this pushes later changes from
# the machine running tofu, via its ssh-agent. It replaces the file: a
# key removed from authorized_keys_file is removed from the container.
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

resource "null_resource" "authorized_keys" {
  depends_on = [null_resource.provision]

  triggers = {
    keys_sha = sha256(file(var.authorized_keys_file))
    target   = "root@${local.container_ip}"
  }

  lifecycle {
    # vmid, not id: id includes the node, so it changes on live migration
    replace_triggered_by = [proxmox_lxc.container.vmid]

    precondition {
      condition     = local.authorized_keys_valid
      error_message = "authorized_keys_file must hold OpenSSH public keys (plus blank or # lines), with LF line endings."
    }
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    environment = {
      TARGET = "root@${local.container_ip}"
      KEYS   = var.authorized_keys_file
      SHA    = sha256(file(var.authorized_keys_file))
    }
    command = local.authorized_keys_push
  }
}
