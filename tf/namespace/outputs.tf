output "namespace" {
  value = kubernetes_namespace_v1.ns.metadata.0.name
}
