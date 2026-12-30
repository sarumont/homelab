resource "kubernetes_namespace_v1" "pihole_ns" {
  metadata {
    name = "pihole"
  }
}

resource "random_password" "admin_password" {
  length           = 32
  special          = true
}

resource "helm_release" "unbound" {
  name       = "unbound"
  repository = "https://sarumont.github.io/homelab"
  chart      = "unbound"
  version    = var.unbound_chart_version
  namespace  = kubernetes_namespace_v1.pihole_ns.metadata.0.name
  values = [
<<EOT
image: 
  tag: ${var.unbound_image_tag}

service:
  spec:
    loadBalancerIP: ${var.unbound_ip}

additionalConfig: |
    ${var.unbound_additional_config}
EOT
  ]
}

resource "helm_release" "pihole" {
  name       = var.pihole_release_name
  repository = "https://mojo2600.github.io/pihole-kubernetes/"
  chart      = "pihole"
  version    = var.chart_version
  namespace  = kubernetes_namespace_v1.pihole_ns.metadata.0.name

  # Note that these won't show up in the Web UI, but they will work
  set = concat(
    [for idx, val in var.custom_dns_entries : {
      name  = "dnsmasq.customDnsEntries[${idx}]"
      value = "${val}"
    }],

    [for idx, val in var.custom_cname_entries : {
      name  = "dnsmasq.customCnameEntries[${idx}]"
      value = "${val}"
    }],
  )
  values = [
<<EOT
extraEnvVars: 
  TZ: ${var.timezone}
  FTLCONF_dns_listeningMode: 'all'

podDnsConfig:
  enabled: true
  policy: "None"
  nameservers:
  - 127.0.0.1
  - ${var.unbound_ip}
  - 9.9.9.9

DNS1: ${var.unbound_ip}
DNS2: ""

hostname: pihole

adminPassword: "${random_password.admin_password.result}"

persistentVolumeClaim:
  enabled: true
  storageClass: ${var.storage_class}

# allow both the web and DNS servers to run on the same IP
serviceWeb:
  loadBalancerIP: ${var.ip}
  annotations:
    metallb.universe.tf/allow-shared-ip: pihole-svc
  type: LoadBalancer

serviceDns:
  loadBalancerIP: ${var.ip}
  annotations:
    metallb.universe.tf/allow-shared-ip: pihole-svc
  type: LoadBalancer

# not using DHCP
serviceDhcp:
  enabled: false
EOT
  ]
}

moved {
  from = kubernetes_namespace.pihole_ns
  to   = kubernetes_namespace_v1.pihole_ns
}
