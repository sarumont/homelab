variable "chart_version" {
  description = "Version of the Longhorn Helm chart to use"
  default     = "1.13.1"
}

variable "default_class" {
  description = "Make the replicated `longhorn` StorageClass the cluster default"
  type        = bool
  default     = false
}

variable "backup_target" {
  description = "Longhorn backup target, e.g. nfs://host:/path; null for none (also skips the backup job)"
  type        = string
  default     = null
}

variable "backup_cron" {
  description = "Cron schedule for the daily volume backup"
  type        = string
  default     = "0 3 * * *"
}

variable "backup_retain" {
  description = "Backups to keep per volume"
  type        = number
  default     = 7
}

variable "values" {
  description = "Extra raw YAML values for the chart, applied after the module's own (e.g. ingress)"
  type        = list(string)
  default     = []
}
