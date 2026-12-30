resource "kubernetes_namespace_v1" "ns" {
  metadata {
    name = var.namespace
  }
}

resource "helm_release" "plex" {
  name       = var.release_name
  repository = "oci://oci.trueforge.org/truecharts"
  chart      = "plex"
  version    = var.chart_version
  namespace  = kubernetes_namespace_v1.ns.metadata.0.name

  set = concat(
    [for idx, val in var.nfs_volumes : {
      name  = "persistence.${val.name}.enabled"
      value = true
    }],

    [for idx, val in var.nfs_volumes : {
      name  = "persistence.${val.name}.type"
      value = "nfs"
    }],

    [for idx, val in var.nfs_volumes : {
      name  = "persistence.${val.name}.mountPath"
      value = "/media/${val.name}"
    }],

    [for idx, val in var.nfs_volumes : {
      name  = "persistence.${val.name}.path"
      value = "${val.path}"
    }],

    [for idx, val in var.nfs_volumes : {
      name  = "persistence.${val.name}.server"
      value = "${val.server}"
    }],

    # /shared is Plex's "Downloads temporary directory": converted
    # downloads (tens of GB) land here. The chart default is a disk-backed
    # emptyDir on the node's OS disk.
    var.shared_nfs == null ? [] : [
      { name = "persistence.shared.type", value = "nfs" },
      { name = "persistence.shared.server", value = var.shared_nfs.server },
      { name = "persistence.shared.path", value = var.shared_nfs.path },
    ]
  )

  values = [
<<EOT
plex:
  serverIP: ${var.ip}
service:
  main:
    type: LoadBalancer
    loadBalancerIP: ${var.ip}
    annotations:
      metallb.io/address-pool: ${var.lb_pool}
resources: 
  requests: 
    gpu.intel.com/i915: "1" 
    # Measured ~500Mi while streaming (sarumont/infra#127); the limit
    # leaves room for transcode spikes.
    memory: 1Gi
  limits: 
    gpu.intel.com/i915: "1" 
    memory: 8Gi
persistence:
  config:
    storageClass: ${var.config_storage_class}
    size: ${var.config_size}
  transcode:
    size: 4Gi
EOT
  ]
}

resource "kubernetes_service_v1" "plex_nodeport" {
  metadata {
    name = "plex-nodeport"
    namespace = kubernetes_namespace_v1.ns.metadata.0.name
  }
  spec {
    selector = {
      "app.kubernetes.io/name" = "plex"
      "app.kubernetes.io/instance" = var.release_name
      "pod.name" = "main"
    }
    type = "NodePort"
    port {
      node_port   = 32400
      port        = 32400
      target_port = 32400
    }
  }
}

moved {
  from = kubernetes_namespace.ns
  to   = kubernetes_namespace_v1.ns
}

# kubernetes_service has no moved support to _v1: forget the old address and
# adopt the existing object at the new one.
removed {
  from = kubernetes_service.plex_nodeport

  lifecycle {
    destroy = false
  }
}

import {
  to = kubernetes_service_v1.plex_nodeport
  id = "${var.namespace}/plex-nodeport"
}
