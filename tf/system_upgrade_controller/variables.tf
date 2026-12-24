variable "controller_version" {
  description = "system-upgrade-controller release whose manifests are applied"
  type        = string
  default     = "v0.21.1"
}

variable "k3s_version" {
  description = <<EOF
k3s release the server Plan upgrades every server node to, e.g.
v1.37.4+k3s1. Keep it the same as proxmox_k3s_cluster's k3s_version so
rebuilt nodes match. Downgrades fail the Plan, and minor versions must not
be skipped.
EOF
  type        = string
  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+\\+k3s[0-9]+$", var.k3s_version))
    error_message = "The k3s_version value must be a k3s release tag such as v1.37.4+k3s1."
  }
}
