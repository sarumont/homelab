resource "helm_release" "longhorn" {
  name             = "longhorn"
  repository       = "https://charts.longhorn.io"
  chart            = "longhorn"
  version          = var.chart_version
  namespace        = "longhorn-system"
  create_namespace = true
  timeout          = 900

  values = concat([
    <<EOT
persistence:
  defaultClass: ${var.default_class}
  defaultClassReplicaCount: 2
  reclaimPolicy: Retain
defaultSettings:
  defaultReplicaCount: 2
  # /var/lib/longhorn is a dedicated disk (proxmox_k3s_cluster
  # longhorn_disk_size), so there's no OS to protect on it
  storageReservedPercentageForDefaultDisk: 10
  # let pods of a dead node's StatefulSets/Deployments reschedule elsewhere
  nodeDownPodDeletionPolicy: delete-both-statefulset-and-deployment-pod
  # Drains (reboots) must not block on longhorn-single volumes, whose only
  # replica is always on the drained node. Allows the drain once that
  # replica is stopped; the data stays on the node's disk. Rebuilding a
  # node destroys that disk, so check that every volume is healthy first.
  nodeDrainPolicy: allow-if-replica-is-stopped
defaultBackupStore:
  backupTarget: ${var.backup_target == null ? "~" : var.backup_target}
EOT
  ], var.values)
}

# Backs up every volume not assigned to another recurring-job group.
# kubectl_manifest, not kubernetes_manifest: the latter needs the CRD at
# plan time, which a fresh cluster doesn't have yet.
resource "kubectl_manifest" "backup_job" {
  count           = var.backup_target == null ? 0 : 1
  depends_on      = [helm_release.longhorn]
  validate_schema = false

  yaml_body = yamlencode({
    apiVersion = "longhorn.io/v1beta2"
    kind       = "RecurringJob"
    metadata = {
      name      = "daily-backup"
      namespace = "longhorn-system"
    }
    spec = {
      task        = "backup"
      cron        = var.backup_cron
      retain      = var.backup_retain
      concurrency = 1
      groups      = ["default"]
    }
  })
}

# One replica, kept on the pod's node: for workloads that replicate
# themselves (CNPG instances), where Longhorn replicas would only double
# the copies.
resource "kubernetes_storage_class_v1" "single" {
  depends_on = [helm_release.longhorn]

  metadata {
    name = "longhorn-single"
  }
  storage_provisioner    = "driver.longhorn.io"
  reclaim_policy         = "Retain"
  volume_binding_mode    = "WaitForFirstConsumer"
  allow_volume_expansion = true
  parameters = {
    numberOfReplicas    = "1"
    dataLocality        = "strict-local"
    staleReplicaTimeout = "30"
    fsType              = "ext4"
  }
}
