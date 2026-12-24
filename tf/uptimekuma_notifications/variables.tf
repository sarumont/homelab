variable "home_assistant_url" {
  description = "Home Assistant base URL, reachable from Uptime Kuma (e.g. http://homeassistant.homelab.sigil.org:8123)."
  type        = string
}

variable "home_assistant_token" {
  description = "Home Assistant long-lived access token Uptime Kuma uses to call the notify service."
  type        = string
  sensitive   = true
}

variable "home_assistant_notify_service" {
  description = "Home Assistant notify service, without the notify. prefix (e.g. mobile_app_phone)."
  type        = string
}

variable "smtp_host" {
  description = "SMTP server for the email fallback."
  type        = string
  default     = "smtp.gmail.com"
}

variable "smtp_port" {
  description = "SMTP port. 587 uses STARTTLS."
  type        = number
  default     = 587
}

variable "smtp_username" {
  description = "SMTP username."
  type        = string
}

variable "smtp_password" {
  description = "SMTP password (for Gmail, an app password)."
  type        = string
  sensitive   = true
}

variable "email_from" {
  description = "Sender address for the email fallback."
  type        = string
}

variable "email_to" {
  description = "Recipient(s) for the email fallback, comma-separated."
  type        = string
}

variable "home_assistant_token_version" {
  description = "Any value that changes with the token (e.g. a hash of its sops file), so a new token is sent. Don't hash the token itself: this is stored in state."
  type        = string
}

variable "smtp_password_version" {
  description = "Any value that changes with the SMTP password (e.g. a hash of its sops file). Stored in state, like home_assistant_token_version."
  type        = string
}
