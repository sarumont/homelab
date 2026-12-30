# MetalLB
resource "kubernetes_manifest" "lb_pool" {
  manifest = {
    "apiVersion" = "metallb.io/v1beta1"
    "kind"       = "IPAddressPool"
    "metadata" = {
      "name"      = "lb-pool"
      "namespace"  = "metallb-system" # this is hardcoded in the metallb module for the moment
    }
    "spec" = {
      "addresses" = [
        var.lb_pool
      ]
    }
  }
}

resource "kubernetes_manifest" "lb_advertisement" {
  manifest = {
    "apiVersion" = "metallb.io/v1beta1"
    "kind"       = "L2Advertisement"
    "metadata" = {
      "name"      = "lb-pool-advertisement"
      "namespace"  = "metallb-system"
    }
    "spec" = {
      "ipAddressPools" = [
        kubernetes_manifest.lb_pool.manifest.metadata.name
      ]
    }
  }
}

# Nginx ingress
resource "kubernetes_namespace_v1" "ingress_nginx" {
  metadata {
    name = "ingress-nginx"
  }
}

resource "helm_release" "ingress_nginx" {
  name       = "ingress-nginx"
  repository = "https://kubernetes.github.io/ingress-nginx"
  chart      = "ingress-nginx"
  version    = var.nginx_chart_version
  namespace  = kubernetes_namespace_v1.ingress_nginx.metadata.0.name

  values = [
<<EOT
controller:
  service:
    enableHttps: false
    internal:
      loadBalancerIP: ${var.ingress_ip}
EOT
  ]
}

# Create a record for the internal ingress controller
resource "dnsimple_zone_record" "ingress" {
  zone_name = "${var.dnsimple_domain}"
  name      = "${var.dnsimple_internal_ingress_record}"
  value     = "${var.ingress_ip}"
  type      = "A"
  ttl       = "${var.dnsimple_record_ttl}"
}

# Nginx ingress -- external traffic
resource "kubernetes_namespace_v1" "ingress_nginx_external" {
  metadata {
    name = "ingress-nginx-external"
  }
}

resource "helm_release" "ingress_nginx_external" {
  name       = "ingress-nginx-external"
  repository = "https://kubernetes.github.io/ingress-nginx"
  chart      = "ingress-nginx"
  version    = var.nginx_chart_version
  namespace  = kubernetes_namespace_v1.ingress_nginx_external.metadata.0.name

  values = [
<<EOT
controller:
  service:
    enableHttps: true
    internal:
      loadBalancerIP: ${var.external_ingress_ip}
  ingressClassResource:
    name: nginx-external
    controllerValue: k8s.io/ingress-nginx-external
  ingressClass: nginx-external
EOT
  ]
}

# hello world app
resource "helm_release" "hello_world" {
  name       = "hello-world"
  repository = "https://cloudecho.github.io/charts/"
  chart      = "hello"
  version    = var.hello_world_chart_version
  namespace  = "default"

  set = concat(
    [
      {
        name = "ingress.enabled"
        value = false
      },
    ]
  )
}

resource "kubernetes_ingress_v1" "hello_world_ingress" {
  metadata {
    name = "hello-world-ingress"
  }
  wait_for_load_balancer = true

  spec {
    ingress_class_name = "nginx"
    rule {
      host = "hello.${var.cluster_domain}"
      http {
        path {
          backend {
            service {
              name = "hello-world"
              port {
                number = 8080
              }
            }
          }
          path = "/"
        }
      }
    }
  }
}

# cert-manager
#
# Inlined from terraform-iaac/cert-manager/kubernetes instead of calling
# it as a module - that module's required_providers unconditionally
# declares alekc/kubectl (a second, different kubectl fork from the
# gavinbunney/kubectl used everywhere else in this repo), and Terraform
# demands a provider configuration for it regardless of whether the
# resource using it is actually created (cluster_issuer_create = false
# disables the resource but not the requirement). Passing one through
# providers = {} under any local name hit a real terraform bug (non-
# HashiCorp provider passthrough reports a false "Provider type
# mismatch" on module init, confirmed with correct, verified config on
# every side - not fixable by renaming). Inlining the handful of
# resources the module actually creates avoids needing alekc/kubectl at
# all: everything here uses providers already configured for this repo.
#
# base was already applied for real before this change, via the
# original module - these moved blocks tell terraform the resources
# were renamed, not destroyed and recreated, so the existing live
# namespace/helm release/certificates are preserved rather than
# torn down.
moved {
  from = module.cert_manager.kubernetes_namespace_v1.cert_manager[0]
  to   = kubernetes_namespace_v1.cert_manager
}

moved {
  from = module.cert_manager.helm_release.cert_manager
  to   = helm_release.cert_manager
}

moved {
  from = module.cert_manager.time_sleep.wait
  to   = time_sleep.cert_manager_wait
}

# No moved block for the ClusterIssuer: `moved` cannot cross providers
# (confirmed - "provider gavinbunney/kubectl does not support moved
# operations across resource types and providers"), and the old
# resource was created via alekc/kubectl, the new one via
# gavinbunney/kubectl. Migrated instead via a one-time
# `terraform state rm` on the old address - kubectl_manifest's apply
# is idempotent, so the new resource re-applying the identical
# manifest against the already-existing ClusterIssuer is a safe no-op,
# not a duplicate or conflict.

resource "kubernetes_namespace_v1" "cert_manager" {
  metadata {
    annotations = {
      name = "cert-manager"
    }
    name = "cert-manager"
  }
}

resource "helm_release" "cert_manager" {
  chart      = "cert-manager"
  repository = "https://charts.jetstack.io"
  name       = "cert-manager"
  namespace  = kubernetes_namespace_v1.cert_manager.metadata.0.name
  version    = var.cert_manager_chart_version

  create_namespace = false

  set = [
    {
      name  = "crds.enabled"
      value = true
    },
    {
      name  = "crds.keep"
      value = true
    },
  ]

  depends_on = [kubernetes_namespace_v1.cert_manager]
}

resource "time_sleep" "cert_manager_wait" {
  create_duration = "60s"

  depends_on = [helm_release.cert_manager]
}

resource "kubectl_manifest" "cert_manager_cluster_issuer" {
  validate_schema = false

  yaml_body = yamlencode({
    apiVersion = "cert-manager.io/v1"
    kind       = "ClusterIssuer"
    metadata = {
      name = "cert-manager"
    }
    spec = {
      acme = {
        server         = "https://acme-v02.api.letsencrypt.org/directory"
        preferredChain = "ISRG Root X1"
        email          = var.issuer_email
        privateKeySecretRef = {
          name = "cert-manager-private-key"
        }
        solvers = [
          {
            http01 = {
              ingress = {
                ingressClassName = "nginx"
              }
            }
          },
        ]
      }
    }
  })

  depends_on = [time_sleep.cert_manager_wait]
}

resource "helm_release" "cert-manager-dnsimple" {
  name       = "cert-manager-webhook-dnsimple"
  repository = "https://puzzle.github.io/cert-manager-webhook-dnsimple"
  chart      = "cert-manager-webhook-dnsimple"
  version    = var.dnsimple_webhook_chart_version
  namespace  = "cert-manager"
  depends_on = [helm_release.cert_manager]

  values = [
<<EOT
groupName: ${var.issuer_group_name}
dnsimple:
  token: ${var.dnsimple_token}
  accountID: ${var.dnsimple_account}
clusterIssuer:
  email: ${var.issuer_email}
  production:
    enabled: true
  staging:
    enabled: true
EOT
  ]
}

# NFD
resource "kubernetes_namespace_v1" "nfd_ns" {
  metadata {
    name = "node-feature-discovery"
  }
}

resource "helm_release" "nfd" {
  name       = "node-feature-discovery"
  repository = "https://kubernetes-sigs.github.io/node-feature-discovery/charts"
  chart      = "node-feature-discovery"
  version    = var.nfd_chart_version
  namespace  = kubernetes_namespace_v1.nfd_ns.metadata.0.name
}

# external hello world
resource "helm_release" "hello_world_external" {
  name       = "hello-world-external"
  repository = "https://cloudecho.github.io/charts/"
  chart      = "hello"
  version    = var.hello_world_chart_version
  namespace  = "default"

  set = concat(
    [
      {
        name = "ingress.enabled"
        value = false
      },
    ]
  )
}

resource "kubernetes_ingress_v1" "hello_world_ingress_external" {
  metadata {
    name = "hello-world-ingress-external"
    annotations = {
      "cert-manager.io/cluster-issuer" = "cert-manager-webhook-dnsimple-production"
    }
  }
  wait_for_load_balancer = true

  spec {
    ingress_class_name = "nginx-external"
    rule {
      host = "co.ddns.sigil.org" # test value
      http {
        path {
          backend {
            service {
              name = "hello-world-external"
              port {
                number = 8080
              }
            }
          }
          path = "/"
        }
      }
    }
    tls {
      hosts = [
        "co.ddns.sigil.org"
      ]
      secret_name = "hello-tls-secret"
    }
  }
}

moved {
  from = kubernetes_namespace.ingress_nginx
  to   = kubernetes_namespace_v1.ingress_nginx
}

moved {
  from = kubernetes_namespace.ingress_nginx_external
  to   = kubernetes_namespace_v1.ingress_nginx_external
}

moved {
  from = kubernetes_namespace.nfd_ns
  to   = kubernetes_namespace_v1.nfd_ns
}
