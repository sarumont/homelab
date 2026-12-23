resource "helm_release" "longhorn" {
  name             = "longhorn"
  repository       = "https://charts.longhorn.io"
  chart            = "longhorn"
  version          = var.chart_version
  namespace        = "longhorn-system"
  create_namespace = true
  timeout          = 900

  values = [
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
EOT
  ]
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
