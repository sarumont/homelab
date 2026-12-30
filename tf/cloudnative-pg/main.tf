resource "kubernetes_namespace_v1" "ns" {
  metadata {
    name = var.namespace
  }
}

resource "helm_release" "cnpg" {
  name       = var.release_name
  namespace  = kubernetes_namespace_v1.ns.metadata.0.name
  chart      = "cloudnative-pg"
  repository = "https://cloudnative-pg.github.io/charts"
  version    = var.chart_version
}

moved {
  from = kubernetes_namespace.ns
  to   = kubernetes_namespace_v1.ns
}
