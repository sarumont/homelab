variable "chart_version" {
  description = "Version of the kured Helm chart to use"
  default     = "6.1.0"
}

variable "timezone" {
  description = "Time zone for the reboot window (Go time zone name)"
  type        = string
}

variable "start_time" {
  description = "Reboot only after this time of day (HH:MM)"
  default     = "02:00"
}

variable "end_time" {
  description = "Reboot only before this time of day (HH:MM)"
  default     = "05:00"
}

variable "lock_release_delay" {
  description = "How long to hold the reboot lock after the rebooted node is back (Go duration)"
  default     = "1h"
}
