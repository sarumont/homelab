variable "chart_version" {
  description = "Version of the Longhorn Helm chart to use"
  default     = "1.13.1"
}

variable "default_class" {
  description = "Make the replicated `longhorn` StorageClass the cluster default"
  type        = bool
  default     = false
}
