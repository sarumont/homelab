variable "authorized_keys_file" {
  description = "Path to file containing public SSH keys for remoting into nodes."
  type        = string
}

variable "network_gateway" {
  description = "IP address of the network gateway."
  type        = string
  validation {
    # condition     = can(regex("^[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}/[0-9]{1,2}$", var.network_gateway))
    condition     = can(regex("^[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}$", var.network_gateway))
    error_message = "The network_gateway value must be a valid ip."
  }
}

variable "lan_subnet" {
  description = <<EOF
Subnet used by the LAN network. Note that only the bit count number at the end
is acutally used, and all other subnets provided are secondary subnets.
EOF
  type        = string
  validation {
    condition     = can(regex("^[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}/[0-9]{1,2}$", var.lan_subnet))
    error_message = "The lan_subnet value must be a valid cidr range."
  }
}

variable "control_plane_subnet" {
  description = <<EOF
EOF
  type        = string
  validation {
    condition     = can(regex("^[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}/[0-9]{1,2}$", var.control_plane_subnet))
    error_message = "The control_plane_subnet value must be a valid cidr range."
  }
}

variable "cluster_name" {
  default     = "k3s"
  type        = string
  description = "Name of the cluster used for prefixing cluster components (ie nodes)."
}

variable "node_template" {
  type        = string
  description = <<EOF
Proxmox vm to use as a base template for all nodes. Can be a template or
another vm that supports cloud-init.
EOF
}

variable "proxmox_resource_pool" {
  description = "Resource pool name to use in proxmox to better organize nodes."
  type        = string
  default     = ""
}

variable "support_node_settings" {
  type = object({
    // nodes the VM may run on; it stays where it is if live-migrated
    // between them, and a random one is picked on creation
    proxmox_nodes  = list(string),
    cores          = optional(number, 2),
    sockets        = optional(number, 1),
    // "host" only live-migrates between identical CPUs
    cpu_type       = optional(string, "host"),
    balloon        = optional(number, 1024),
    memory         = optional(number, 4096),
    storage_id     = optional(string, "local-lvm"),
    disk_size      = optional(string, "10G"),
    user           = optional(string, "support"),
    db_name        = optional(string, "k3s"),
    db_user        = optional(string, "k3s"),
    network_bridge = optional(string, "vmbr0"),
    network_tag    = optional(number, 0),
    // MariaDB settings for kine, applied on VM creation only
    // (sarumont/infra#127). The only clients are the k3s servers.
    // innodb_buffer_pool_size: about twice the kine table (120M after an
    // OPTIMIZE TABLE). At 512M, mariadbd was OOM-killed three times in a day
    // on a 2 GiB VM
    db_buffer_pool = optional(string, "256M"),
    // max_connections: a write burst exhausted the stock 151
    db_max_connections = optional(number, 300),
    // max_connect_errors: the stock 100 blocked a crash-looping server's
    // host until a manual flush-hosts
    db_max_connect_errors = optional(number, 100000),
  })
}

variable "support_node_backup_share" {
  description = <<EOF
NFS share (host:/path) the support node dumps the k3s database to daily,
under k3s/. Empty skips setting it up; it does not remove an existing timer.
EOF
  type        = string
  default     = ""
}

variable "support_node_backup_push_url" {
  description = "Uptime Kuma push URL hit after each successful k3s database dump."
  type        = string
  default     = ""
  sensitive   = true
}

variable "node_pools" {
  description = "Node pool definitions for the cluster."
  type = list(object({
    name         = string,
    size         = number,
    proxmox_node = string,

    // subnet used for the 0th interface
    subnet = string,

    // subnets used for the nth interfaces defined in the networks object below
    // must be specified like this due to how the underlying module specifies 
    // the "ipconfigX" parameters
    subnet1 = optional(string),
    subnet2 = optional(string),
    subnet3 = optional(string),

    // bitmask of the network, not the subnet for the nodes
    bitmask1 = optional(string),
    bitmask2 = optional(string),
    bitmask3 = optional(string),

    // has to be duplicated because we cannot reference another var here
    template = string,

    taints   = optional(list(string), []),
    ciupgrade    = optional(bool, false)

    cores          = optional(number, 2),
    sockets        = optional(number, 1),
    balloon        = optional(number, 1024),
    memory         = optional(number, 4096),
    storage_type   = optional(string, "scsi"),
    storage_id     = optional(string, "local-lvm"),
    cloudinit_storage_id     = optional(string, "local-lvm"),
    disk_size      = optional(string, "20G"),
    // dedicated Longhorn disk (scsi1 on longhorn_storage_id), mounted at
    // /var/lib/longhorn when the node is created; null for none.
    // Set it at creation: on an existing node it attaches a disk nothing
    // formats (replace the node instead). Unsetting it deletes the disk
    // and every replica on it.
    longhorn_disk_size = optional(string),
    // storage for the Longhorn disk; null means storage_id. To change it
    // on a running node, move the disk first (qm disk move <vmid> scsi1
    // <storage> --delete 1), then set this to match.
    longhorn_storage_id = optional(string),
    user           = optional(string, "k3s"),

    networks       = list(object({
      bridge       = optional(string, "vmbr0"),
      tag          = optional(number, 0),
    }))

    // list of PCI ID mappings to use for these VMs
    pci_mappings   = optional(list(object({
      mapping_id   = string,
      pcie         = optional(bool, true)
      primary_gpu  = optional(bool, false)
      rombar       = optional(bool, true)
    })), [])

    use_srvio      = optional(bool, false)
  }))
}

variable "api_hostnames" {
  description = "Alternative hostnames for the API server."
  type        = list(string)
  default     = []
}

variable "k3s_disable_components" {
  description = "List of components to disable. Ref: https://rancher.com/docs/k3s/latest/en/installation/install-options/server-config/#kubernetes-components"
  type        = list(string)
  default     = []
}

variable "http_proxy" {
  default     = ""
  type        = string
  description = "http_proxy"
}

variable "nameserver" {
  default     = ""
  type        = string
  description = "nameserver"
}

variable "kubelet_args" {
  description = "kubelet args written to each node's k3s config drop-in; k3s restarts when they change. Defaults reserve headroom for k3s/OS so a full node evicts pods instead of going NotReady."
  type        = list(string)
  default = [
    "system-reserved=cpu=250m,memory=512Mi",
    "kube-reserved=cpu=250m,memory=1Gi",
    // replaces kubelet's whole default map: keep the other defaults
    "eviction-hard=memory.available<500Mi,nodefs.available<10%,nodefs.inodesFree<5%,imagefs.available<15%,imagefs.inodesFree<5%",
  ]
}

variable "k3s_version" {
  description = <<EOF
k3s release installed on new nodes (INSTALL_K3S_VERSION), e.g. v1.37.4+k3s1.
Only read when a node is created, so changing it never replaces a node.
Running nodes are upgraded in place by the system_upgrade_controller
module's Plan; keep both on the same version.
EOF
  type        = string
  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+\\+k3s[0-9]+$", var.k3s_version))
    error_message = "The k3s_version value must be a k3s release tag such as v1.37.4+k3s1."
  }
}
