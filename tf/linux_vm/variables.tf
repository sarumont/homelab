variable "proxmox_node" {
  description = "Target Proxmox node for the VM. Set this or proxmox_nodes."
  type        = string
  default     = null
}

variable "proxmox_nodes" {
  description = "Proxmox nodes the VM may live on. It's created on one of them and may migrate between them. Overrides proxmox_node."
  type        = list(string)
  default     = null

  validation {
    condition     = var.proxmox_nodes == null ? var.proxmox_node != null : length(var.proxmox_nodes) > 0
    error_message = "Set proxmox_node, or a non-empty proxmox_nodes."
  }
}

variable "hostname" {
  description = "VM hostname."
  type        = string
}

variable "machine" {
  description = "QEMU machine type. Use 'q35' for PCIe passthrough; defaults to PVE default (i440fx)."
  type        = string
  default     = ""
}

variable "bios" {
  description = "BIOS type: 'seabios' or 'ovmf'. Use 'ovmf' with q35 for PCIe passthrough."
  type        = string
  default     = "seabios"
}

variable "efi_storage_id" {
  description = "Storage ID for the EFI disk. Required when bios = 'ovmf'."
  type        = string
  default     = ""
}

variable "template" {
  description = "Cloud-init template name to clone."
  type        = string
}

variable "storage_id" {
  description = "Storage ID for the VM disk."
  type        = string
  default     = "local-lvm"
}

variable "cloudinit_storage_id" {
  description = "Storage ID for the cloud-init drive."
  type        = string
}

variable "disk_size" {
  description = "OS disk size (e.g. 32G)."
  type        = string
  default     = "32G"
}

variable "cores" {
  description = "Number of vCPUs."
  type        = number
  default     = 2
}

variable "memory" {
  description = "RAM in MB."
  type        = number
  default     = 2048
}

variable "user" {
  description = "Cloud-init user."
  type        = string
  default     = "ubuntu"
}

variable "networks" {
  description = "Network interfaces: bridge, tag (0 = untagged), ip (CIDR), gateway (optional)."
  type = list(object({
    bridge  = string
    tag     = optional(number, 0)
    ip      = string
    gateway = optional(string, "")
  }))
}

variable "nameserver" {
  description = "DNS server IP."
  type        = string
}

variable "authorized_keys_file" {
  description = "Path to file containing public SSH keys."
  type        = string
}

variable "timezone" {
  description = "Timezone for the VM (e.g. America/Denver)."
  type        = string
  default     = "UTC"
}

variable "nfs_mounts" {
  description = "NFS shares to mount inside the VM."
  type = list(object({
    server      = string
    path        = string
    mount_point = string
  }))
  default = []
}

variable "directories" {
  description = "Paths to mkdir -p after NFS mounts are ready."
  type        = list(string)
  default     = []
}

variable "sysctl_settings" {
  description = "Custom sysctl key-value pairs."
  type        = map(string)
  default     = {}
}

variable "docker_compose_content" {
  description = "Full docker-compose.yml content to deploy. Null skips Docker entirely (no install, no compose/.env push, no deploy; env_vars ignored) for VMs whose workload is installed another way. Choose at creation: nulling it on an existing VM does not uninstall Docker or stop containers."
  type        = string
  default     = null
}

variable "env_vars" {
  description = "Environment variables written to /opt/docker/.env."
  type        = map(string)
  default     = {}
  sensitive   = true
}

variable "install_intel_gpu" {
  description = "Install Intel GPU drivers and configure /dev/dri permissions. Enable when passing through an Intel iGPU."
  type        = bool
  default     = false
}

variable "pci_devices" {
  description = "PCI/PCIe devices to pass through. Use mapping_id for Proxmox resource mappings, raw_id for direct PCI addresses."
  type = list(object({
    mapping_id  = optional(string)
    raw_id      = optional(string)
    pcie        = optional(bool, true)
    rombar      = optional(bool, true)
    primary_gpu = optional(bool, false)
  }))
  default = []
}

variable "usb_devices" {
  description = "USB devices to pass through. Use device_id (vendor:product) or mapping_id for Proxmox resource mappings."
  type = list(object({
    device_id  = optional(string)
    mapping_id = optional(string)
    usb3       = optional(bool, false)
  }))
  default = []
}

variable "auto_reboot_time" {
  description = "Time (HH:MM, guest timezone) unattended-upgrades reboots the guest at when an upgrade needs a reboot (/var/run/reboot-required). null: never reboot automatically."
  type        = string
  default     = null

  validation {
    condition     = var.auto_reboot_time == null || can(regex("^([01][0-9]|2[0-3]):[0-5][0-9]$", var.auto_reboot_time))
    error_message = "auto_reboot_time must be HH:MM (24h) or null."
  }
}
