locals {
  release_url = "https://github.com/rancher/system-upgrade-controller/releases/download/${var.controller_version}"
}

# Upstream release manifests, pinned by controller_version (GitHub releases
# of this repo are immutable)
data "http" "crd" {
  url = "${local.release_url}/crd.yaml"

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "No crd.yaml in system-upgrade-controller ${var.controller_version}."
    }
  }
}

data "http" "controller" {
  url = "${local.release_url}/system-upgrade-controller.yaml"

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "No system-upgrade-controller.yaml in system-upgrade-controller ${var.controller_version}."
    }
  }
}

data "kubectl_file_documents" "crd" {
  content = data.http.crd.response_body
}

data "kubectl_file_documents" "controller" {
  content = data.http.controller.response_body
}

locals {
  controller_docs = data.kubectl_file_documents.controller.manifests
  namespace_docs  = { for k, v in local.controller_docs : k => v if yamldecode(v).kind == "Namespace" }
  other_docs      = { for k, v in local.controller_docs : k => v if yamldecode(v).kind != "Namespace" }
}

resource "kubectl_manifest" "crd" {
  for_each  = data.kubectl_file_documents.crd.manifests
  yaml_body = each.value
}

# The namespace first: for_each gives no order within one resource
resource "kubectl_manifest" "namespace" {
  for_each  = local.namespace_docs
  yaml_body = each.value
}

resource "kubectl_manifest" "controller" {
  depends_on = [kubectl_manifest.namespace, kubectl_manifest.crd]

  for_each  = local.other_docs
  yaml_body = each.value
}

# Upgrades every server (all nodes here are servers) one at a time:
# cordon, drain, swap the k3s binary, restart k3s. The job drains before it
# compares binaries, so a new Plan at the running version still drains each
# node once, without restarting k3s.
resource "kubectl_manifest" "server_plan" {
  depends_on = [kubectl_manifest.controller]

  validate_schema = false

  yaml_body = yamlencode({
    apiVersion = "upgrade.cattle.io/v1"
    kind       = "Plan"
    metadata = {
      name      = "k3s-server"
      namespace = "system-upgrade"
    }
    spec = {
      # The nodes are also the only workers: draining two at once would
      # leave nowhere to schedule. The datastore is external (MariaDB on
      # k3s-support), so there's no etcd quorum to protect.
      concurrency = 1
      version     = var.k3s_version
      nodeSelector = {
        matchExpressions = [{
          key      = "node-role.kubernetes.io/control-plane"
          operator = "In"
          values   = ["true"]
        }]
      }
      serviceAccountName = "system-upgrade"
      # node pools may set taints; every server still has to be upgraded
      tolerations = [{ operator = "Exists" }]
      # Drain plus upgrade; the controller's default is 900s. A drain that
      # times out (e.g. Longhorn or CNPG still rebuilding from the previous
      # node) fails the job, which is retried.
      jobActiveDeadlineSecs = 1800
      # PodDisruptionBudgets are respected: no disableEviction, no
      # skipWaitForDeleteTimeout
      drain = {
        force              = true
        ignoreDaemonSets   = true
        deleteEmptydirData = true
        timeout            = "10m"
      }
      upgrade = {
        image = "rancher/k3s-upgrade"
      }
    }
  })
}
