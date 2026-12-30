# MetalLB
resource "kubernetes_namespace_v1" "metallb_ns" {
  metadata {
    name = "metallb-system"
  }
}

resource "helm_release" "metallb" {
  name       = "metallb"
  repository = "https://metallb.github.io/metallb"
  chart      = "metallb"
  namespace  = kubernetes_namespace_v1.metallb_ns.metadata.0.name
  version    = var.metallb_chart_version
}

moved {
  from = kubernetes_namespace.metallb_ns
  to   = kubernetes_namespace_v1.metallb_ns
}
