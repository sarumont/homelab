resource "kubernetes_namespace_v1" "ns" {
  metadata {
    name = var.name
  }
}

moved {
  from = kubernetes_namespace.ns
  to   = kubernetes_namespace_v1.ns
}
